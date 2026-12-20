#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

interface=${1:?Usage: wifi-menu INTERFACE FONT}
font=${2:?Usage: wifi-menu INTERFACE FONT}
rofi_args=(-dmenu -font "$font" -location 3 -yoffset 17 -xoffset 0 -width 60 -no-markup-rows)

notify() {
  local text=$1
  text=${text//&/\&amp;}
  text=${text//</\&lt;}
  text=${text//>/\&gt;}
  text=${text//\"/\&quot;}
  text=${text//\'/\&apos;}
  timeout 3 dunstify -a polybar-details \
    -h string:x-dunst-stack-tag:polybar-network -t 12000 \
    -- 'Wi-Fi controls' "$text"
}

# Decode nmcli's escaped colon-separated fields without interpreting names as
# shell escapes, whitespace-delimited words, or connection identifiers.
split_nm() {
  local text=$1 char field='' escaped=false
  fields=()
  while [[ -n $text ]]; do
    char=${text:0:1}
    text=${text:1}
    if $escaped; then
      field+=$char
      escaped=false
    elif [[ $char == \\ ]]; then
      escaped=true
    elif [[ $char == : ]]; then
      fields+=("$field")
      field=''
    else
      field+=$char
    fi
  done
  if $escaped; then field+="\\"; fi
  fields+=("$field")
}

# Display-only flattening cannot change the BSSID/UUID associated with a row.
display_text() {
  REPLY=${1//$'\n'/ }
  REPLY=${REPLY//$'\r'/ }
  REPLY=${REPLY//$'\t'/ }
}

if ! snapshot=$(timeout 3 nmcli -t --escape yes -f GENERAL.TYPE,GENERAL.NM-MANAGED,GENERAL.STATE device show "$interface" 2>/dev/null); then
  notify "Interface $interface is unavailable to NetworkManager."
  exit 1
fi
type='' managed='' state=''
while IFS= read -r line; do
  split_nm "$line"
  case ${fields[0]} in
    GENERAL.TYPE) type=${fields[1]:-} ;;
    GENERAL.NM-MANAGED) managed=${fields[1]:-} ;;
    GENERAL.STATE) state=${fields[1]:-} ;;
  esac
done <<< "$snapshot"
if [[ $type != wifi || $managed != yes ]]; then
  notify "Interface $interface is not NetworkManager-managed Wi-Fi."
  exit 1
fi
if ! radio=$(timeout 3 nmcli radio wifi 2>/dev/null); then
  notify "Wi-Fi radio state is unavailable for $interface."
  exit 1
fi

labels=() kinds=() identities=() ssids=() securities=()
add_row() {
  labels+=("$1") kinds+=("$2") identities+=("${3:-}")
  ssids+=("${4:-}") securities+=("${5:-}")
}
if [[ $radio == disabled ]]; then
  add_row 'Enable Wi-Fi radio (all adapters)' radio on
else
  if [[ $state == '100 '* ]]; then
    add_row "Disconnect $interface" disconnect
  else
    add_row "Connect $interface automatically" connect
  fi
  add_row 'Disable Wi-Fi radio (all adapters)' radio off
  add_row 'Manual network…' manual
fi

profile_uuids=() profile_names=() profile_ssids=() profile_bssids=() profile_security=()
if [[ $radio != disabled ]]; then
  # Saved UUIDs are distinct from their human-readable names and SSIDs.
  profiles=$(timeout 3 nmcli -t --escape yes -f UUID,TYPE,NAME connection show 2>/dev/null) || profiles=''
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    split_nm "$line"
    uuid=${fields[0]}
    [[ ${fields[1]:-} == 802-11-wireless || ${fields[1]:-} == wifi ]] || continue
    name=${fields[2]:-}
    if ! settings=$(timeout 3 nmcli -t --escape yes -f connection.interface-name,802-11-wireless.ssid,802-11-wireless.bssid,802-11-wireless-security.key-mgmt connection show uuid "$uuid" 2>/dev/null); then
      continue
    fi
    bound_interface='' saved_ssid='' bound_bssid='' key_mgmt=''
    while IFS= read -r setting; do
      split_nm "$setting"
      case ${fields[0]} in
        connection.interface-name) bound_interface=${fields[1]:-} ;;
        802-11-wireless.ssid) saved_ssid=${fields[1]:-} ;;
        802-11-wireless.bssid) bound_bssid=${fields[1]:-} ;;
        802-11-wireless-security.key-mgmt) key_mgmt=${fields[1]:-} ;;
      esac
    done <<< "$settings"
    [[ -z $bound_interface || $bound_interface == -- || $bound_interface == "$interface" ]] || continue
    [[ $bound_bssid != -- ]] || bound_bssid=''
    [[ $key_mgmt != -- ]] || key_mgmt=''
    profile_uuids+=("$uuid") profile_names+=("$name") profile_ssids+=("$saved_ssid")
    profile_bssids+=("$bound_bssid") profile_security+=("$key_mgmt")
    display_text "$name"
    add_row "Saved: $REPLY [$uuid]" saved "$uuid"
  done <<< "$profiles"

  if aps=$(timeout 3 nmcli -t --escape yes -f IN-USE,BSSID,SSID,SECURITY,SIGNAL device wifi list ifname "$interface" --rescan no 2>/dev/null); then
    while IFS= read -r line; do
      [[ -n $line ]] || continue
      split_nm "$line"
      [[ ${#fields[@]} == 5 && -n ${fields[1]} && -n ${fields[2]} ]] || continue
      display_text "${fields[2]}"
      label=$REPLY
      display_text "${fields[3]}"
      add_row "${fields[0]:- } $label — $REPLY ${fields[4]}% [${fields[1]}]" ap "${fields[1]}" "${fields[2]}" "${fields[3]}"
    done <<< "$aps"
  else
    notify "Cached access points are unavailable for $interface; saved and manual connections remain available."
  fi
fi

lines=${#labels[@]}
if (( lines > 8 )); then lines=8; fi
if ! choice=$(printf '%s\n' "${labels[@]}" | rofi "${rofi_args[@]}" -p "Wi-Fi ($interface): " -lines "$lines" -no-custom -format i); then
  exit 0
fi
[[ $choice =~ ^[0-9]+$ ]] || exit 0
choice=$((10#$choice))
(( choice < ${#labels[@]} )) || exit 0

run_nm() {
  if timeout 25 nmcli --wait 20 "$@" >/dev/null 2>&1; then
    notify "Wi-Fi action completed for $interface."
  else
    notify "Wi-Fi action failed for $interface. Check the connection settings or credentials."
    return 1
  fi
}

# Match remembered profiles by the actual SSID, AP binding, and security type,
# never by a substring of their display names. Ambiguity gets its own chooser.
choose_profile() {
  local wanted_ssid=$1 bssid=$2 security=$3 i key compatible picked
  local matches=() names=()
  REPLY=''
  for i in "${!profile_uuids[@]}"; do
    [[ ${profile_ssids[i]} == "$wanted_ssid" ]] || continue
    [[ -z $bssid || -z ${profile_bssids[i]} || ${profile_bssids[i],,} == "${bssid,,}" ]] || continue
    key=${profile_security[i]}
    compatible=false
    if [[ $security == manual ]]; then compatible=true
    elif [[ -z $key && ( -z $security || $security == -- ) ]]; then compatible=true
    elif [[ $key == wpa-psk && $security == *WPA* && $security != *802.1X* ]]; then compatible=true
    elif [[ $key == sae && $security == *WPA3* ]]; then compatible=true
    elif [[ ( $key == wpa-eap || $key == ieee8021x ) && $security == *802.1X* ]]; then compatible=true
    elif [[ $key == none && $security == *WEP* ]]; then compatible=true
    elif [[ $key == owe && $security == *OWE* ]]; then compatible=true
    fi
    $compatible || continue
    matches+=("${profile_uuids[i]}")
    display_text "${profile_names[i]}"
    names+=("$REPLY [${profile_uuids[i]}]")
  done
  if (( ${#matches[@]} == 1 )); then
    REPLY=${matches[0]}
  elif (( ${#matches[@]} > 1 )); then
    if ! picked=$(printf '%s\n' "${names[@]}" | rofi "${rofi_args[@]}" -p 'Saved connection: ' -lines 8 -no-custom -format i); then
      return 1
    fi
    [[ $picked =~ ^[0-9]+$ ]] || return 1
    picked=$((10#$picked))
    (( picked < ${#matches[@]} )) || return 1
    REPLY=${matches[picked]}
  fi
}

case ${kinds[choice]} in
  radio)
    # NetworkManager has no per-interface radio toggle. This global action is
    # deliberately disclosed in the row and only runs after explicit selection.
    if timeout 5 nmcli radio wifi "${identities[choice]}" >/dev/null 2>&1; then
      notify "Wi-Fi radio ${identities[choice]} (all adapters)."
    else
      notify 'Could not change the Wi-Fi radio state (all adapters).'
      exit 1
    fi
    ;;
  disconnect) run_nm device disconnect "$interface" ;;
  connect) run_nm device connect "$interface" ;;
  saved) run_nm connection up uuid "${identities[choice]}" ifname "$interface" ;;
  manual|ap)
    if [[ ${kinds[choice]} == manual ]]; then
      if ! ssid=$(rofi "${rofi_args[@]}" -p 'Network SSID: ' -lines 1 </dev/null); then exit 0; fi
      [[ -n $ssid ]] || exit 0
      bssid='' security=manual
    else
      ssid=${ssids[choice]} bssid=${identities[choice]} security=${securities[choice]}
    fi
    if ! choose_profile "$ssid" "$bssid" "$security"; then exit 0; fi
    if [[ -n $REPLY ]]; then
      args=(connection up uuid "$REPLY" ifname "$interface")
      if [[ -n $bssid ]]; then args+=(ap "$bssid"); fi
      run_nm "${args[@]}"
    else
      # Cached AP selections use BSSID identity; manual entry preserves the SSID
      # verbatim, including commas, colons, spaces, and quotes.
      args=(device wifi connect "${bssid:-$ssid}" ifname "$interface")
      if [[ ${kinds[choice]} == manual ]]; then args+=(hidden yes); fi
      if [[ -n $security && $security != -- ]]; then
        if ! password=$(rofi "${rofi_args[@]}" -p 'Password (blank for none): ' -password -lines 1 </dev/null); then exit 0; fi
        if [[ -n $password ]]; then args+=(password "$password"); fi
      fi
      run_nm "${args[@]}"
      unset password
    fi
    ;;
esac
