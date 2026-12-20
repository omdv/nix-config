# Packaged with writeShellApplication (bash, errexit, nounset, pipefail).
battery=${1:?Usage: polybar-battery-alerts BATTERY}
supply=${POLYBAR_POWER_SUPPLY_ROOT:-/sys/class/power_supply}/$battery

read_attribute() {
    REPLY=""
    if [[ -f $1 && -r $1 ]]; then
        IFS= read -r -n 128 REPLY < "$1" || true
    fi
}

[[ -d $supply ]] || exit 0
read_attribute "$supply/present"
case "$REPLY" in
    0) exit 0 ;;
    1|"") ;;
    *) exit 0 ;;
esac
read_attribute "$supply/status"
case "$REPLY" in
    Discharging|Charging|Full|"Not charging"|Unknown) status=$REPLY ;;
    *) exit 0 ;;
esac
read_attribute "$supply/capacity"
[[ $REPLY =~ ^[0-9]{1,3}$ ]] || exit 0
percent=$((10#$REPLY))
(( percent <= 100 )) || exit 0

# Keep history between oneshots, but not beyond the user's runtime session.
state_dir=${XDG_RUNTIME_DIR:?}/polybar-battery-alerts
state_file=$state_dir/$battery
read_attribute "$state_file"
case "$REPLY" in
    0|1|2) previous=$REPLY ;;
    *) previous=0 ;;
esac
if (( percent >= 25 )); then
    if (( previous > 0 )); then
        rm -f -- "$state_file"
    fi
    exit 0
fi
[[ $status == Discharging ]] || exit 0
if (( percent <= 10 )); then
    level=2
    urgency=critical
    summary="Battery critical — $percent%"
elif (( percent <= 20 )); then
    level=1
    urgency=normal
    summary="Battery low — $percent%"
else
    exit 0
fi
(( level > previous )) || exit 0

umask 077
mkdir -p -- "$state_dir"
temporary=$(mktemp "$state_dir/.${battery}.XXXXXX")
trap 'rm -f -- "$temporary"' EXIT
printf '%s\n' "$level" > "$temporary"
# Failed delivery leaves the previous state intact for the next timer tick.
timeout 3 dunstify -a polybar-battery-alerts -u "$urgency" \
    -h string:x-dunst-stack-tag:polybar-battery-low \
    -- "$summary" "Battery is discharging. Connect external power."
mv -f -- "$temporary" "$state_file"
