#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

interface=${1:?Usage: network-details INTERFACE}
body=''

escape_markup() {
  local text=$1
  text=${text//&/\&amp;}
  text=${text//</\&lt;}
  text=${text//>/\&gt;}
  text=${text//\"/\&quot;}
  text=${text//\'/\&apos;}
  REPLY=$text
}

append() {
  escape_markup "$2"
  body+="${body:+$'\n'}$1: $REPLY"
}

notify() {
  timeout 3 dunstify -a polybar-details \
    -h string:x-dunst-stack-tag:polybar-network -t 12000 \
    -- 'Wi-Fi details' "$body"
}

# nmcli's terse values escape backslashes and colons, not shell syntax.
unescape_nm() {
  local text=$1 char escaped=false
  REPLY=''
  while [[ -n $text ]]; do
    char=${text:0:1}
    text=${text:1}
    if $escaped; then
      REPLY+=$char
      escaped=false
    elif [[ $char == \\ ]]; then
      escaped=true
    else
      REPLY+=$char
    fi
  done
  if $escaped; then REPLY+="\\"; fi
}

append Interface "$interface"
if ! snapshot=$(timeout 3 nmcli -t --escape yes -f GENERAL.TYPE,GENERAL.NM-MANAGED,GENERAL.STATE,IP4.ADDRESS,IP6.ADDRESS device show "$interface" 2>/dev/null); then
  append Status 'Interface unavailable to NetworkManager'
  notify
  exit 1
fi

type='' managed='' state=''
addresses=()
while IFS= read -r line; do
  key=${line%%:*}
  unescape_nm "${line#*:}"
  case $key in
    GENERAL.TYPE) type=$REPLY ;;
    GENERAL.NM-MANAGED) managed=$REPLY ;;
    GENERAL.STATE) state=$REPLY ;;
    IP4.ADDRESS*|IP6.ADDRESS*)
      if [[ -n $REPLY && $REPLY != -- ]]; then addresses+=("$REPLY"); fi
      ;;
  esac
done <<< "$snapshot"
if [[ $type != wifi || $managed != yes ]]; then
  append Status 'Interface is not NetworkManager-managed Wi-Fi'
  notify
  exit 1
fi

radio=$(timeout 3 nmcli radio wifi 2>/dev/null) || radio='unknown'
if [[ $radio == disabled ]]; then
  append Status 'Wi-Fi radio disabled'
elif [[ ! $state =~ ^100($|[[:space:]]) ]]; then
  if [[ $state =~ ^[0-9]+[[:space:]]\(([^()]*)\)$ ]]; then
    state=${BASH_REMATCH[1]}
  fi
  append Status "${state:-Unavailable}"
fi
for address in "${addresses[@]}"; do append 'IP' "$address"; done

# This is local association information, never an Internet reachability check.
link=$(timeout 3 iw dev "$interface" link 2>/dev/null) || link=''
if [[ $link == *'Connected to '* ]]; then
  rx_rate='' tx_rate=''
  while IFS= read -r line; do
    line=${line#"${line%%[![:space:]]*}"}
    case $line in
      'SSID: '*)
        ssid=${line#'SSID: '}
        # iw renders non-printable SSID bytes as \xHH; decode once, as data.
        decoded=''
        while [[ -n $ssid ]]; do
          if [[ $ssid =~ ^\\x([[:xdigit:]]{2}) ]]; then
            printf -v byte '%b' "\\x${BASH_REMATCH[1]}"
            decoded+=$byte
            ssid=${ssid:4}
          else
            decoded+=${ssid:0:1}
            ssid=${ssid:1}
          fi
        done
        append SSID "$decoded"
        ;;
      'signal: '*) append Signal "${line#'signal: '}" ;;
      'freq: '*)
        frequency=${line#'freq: '}
        if [[ $frequency =~ ^[0-9]+$ ]]; then
          band=''
          if (( frequency >= 2400 && frequency < 2500 )); then band=' (2.4 GHz band)'
          elif (( frequency >= 4900 && frequency < 5925 )); then band=' (5 GHz band)'
          elif (( frequency >= 5925 && frequency < 7125 )); then band=' (6 GHz band)'
          fi
          append Frequency "$frequency MHz$band"
        fi
        ;;
      'rx bitrate: '*) rx_rate=${line#'rx bitrate: '} ;;
      'tx bitrate: '*) tx_rate=${line#'tx bitrate: '} ;;
    esac
  done <<< "$link"
  tx_number='' tx_unit='' rx_number='' rx_unit=''
  if [[ $tx_rate =~ ^([0-9]+([.][0-9]+)?)\ ([KMG])Bit/s($|[[:space:]]) ]]; then
    tx_number=${BASH_REMATCH[1]} tx_unit="${BASH_REMATCH[3]}b/s"
  fi
  if [[ $rx_rate =~ ^([0-9]+([.][0-9]+)?)\ ([KMG])Bit/s($|[[:space:]]) ]]; then
    rx_number=${BASH_REMATCH[1]} rx_unit="${BASH_REMATCH[3]}b/s"
  fi
  if [[ -n $tx_number && -n $rx_number && $tx_unit == "$rx_unit" ]]; then
    append 'Link rates' "↑ $tx_number / ↓ $rx_number $tx_unit"
  elif [[ -n $tx_number || -n $rx_number ]]; then
    rates=''
    if [[ -n $tx_number ]]; then rates="↑ $tx_number $tx_unit"; fi
    if [[ -n $rx_number ]]; then rates+="${rates:+ / }↓ $rx_number $rx_unit"; fi
    append 'Link rates' "$rates"
  fi
else
  append Link 'Not associated or link details unavailable'
fi
notify
