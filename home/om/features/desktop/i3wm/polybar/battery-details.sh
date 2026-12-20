# Invoked by writeShellApplication with bash -euo pipefail.
if [[ $# != 2 ]]; then
    printf 'Usage: battery-details BATTERY ADAPTER\n' >&2
    exit 2
fi

battery=$1
adapter=$2
root=${POLYBAR_POWER_SUPPLY_ROOT:-/sys/class/power_supply}
battery_path=$root/$battery

# A missing attribute (including removal during this snapshot) is independent
# of the other readings. Limit reads; do not open special fixture files/FIFOs.
read_attribute() {
    REPLY=
    if [[ -f $1 && -r $1 ]]; then
        { IFS= read -r -n 128 REPLY < "$1"; } 2>/dev/null || :
    fi
}

read_attribute "$root/$adapter/online"
ac=$REPLY
declare -a readings=()
have_reading=0
for attribute in status capacity energy_now energy_full power_now charge_now charge_full current_now voltage_now energy_full_design charge_full_design cycle_count charge_control_end_threshold; do
    read_attribute "$battery_path/$attribute"
    readings+=("$REPLY")
    if [[ -n $REPLY ]]; then
        have_reading=1
    fi
done
read_attribute "$battery_path/present"
available=0
if [[ -d $battery_path && $REPLY != 0 && $have_reading == 1 ]]; then
    available=1
fi

# Only validated, bounded decimal integers enter arithmetic. Energy (uWh)
# pairs with power (uW); charge (uAh) pairs with current (uA). Health uses
# matching full/design units independently of the selected ETA source.
snapshot=$(printf '%s\n' "$available" "$ac" "${readings[@]}" | awk '
    function valid(value, maximum) {
        return value ~ /^[0-9]+$/ && length(value) <= 13 && value + 0 <= maximum
    }
    function positive(value) {
        return valid(value, 1000000000000) && value + 0 > 0
    }
    function duration(hours, minutes) {
        if (hours <= 0 || hours > 8760) return ""
        if (hours * 60 < 1) return "<1 min"
        minutes = int(hours * 60 + 0.5)
        return int(minutes / 60) " h " minutes % 60 " min"
    }
    { field[NR] = $0 }
    END {
        available = field[1] == "1"
        ac = field[2]
        status = field[3]
        percent = field[4]
        energy = field[5]; energy_full = field[6]; power = field[7]
        charge = field[8]; charge_full = field[9]; current = field[10]
        voltage = field[11]
        energy_design = field[12]; charge_design = field[13]
        cycles = field[14]; limit = field[15]
        percent_valid = valid(percent, 100)
        limit_valid = positive(limit) && limit + 0 <= 100
        target = limit_valid ? limit + 0 : 100

        # First line is the optional progress hint, never notification text.
        print available && percent_valid ? percent + 0 : ""
        if (!available) print "Battery unavailable"
        printf "Status: %s\n", status != "" ? status : "unavailable"
        printf "AC: %s\n", ac == "1" ? "connected" : (ac == "0" ? "disconnected" : "unavailable")
        printf "Charge: %s\n", percent_valid ? (percent + 0) "%" : "unavailable"

        if (available && (status == "Charging" || status == "Discharging")) {
            if (valid(energy, 1000000000000) && positive(energy_full) && energy + 0 <= energy_full + 0 && positive(power)) {
                remaining = energy + 0; full = energy_full + 0; rate = power + 0
            } else if (valid(charge, 1000000000000) && positive(charge_full) && charge + 0 <= charge_full + 0 && positive(current)) {
                remaining = charge + 0; full = charge_full + 0; rate = current + 0
            }
            estimate = ""
            if (rate > 0) {
                if (status == "Discharging") estimate = duration(remaining / rate)
                # AC explicitly absent contradicts active charging. Missing AC
                # does not invalidate the battery driver reporting Charging.
                else if (ac != "0" && (!percent_valid || percent + 0 < target))
                    estimate = duration((full * target / 100 - remaining) / rate)
            }
            if (status == "Charging") {
                printf "Time to %d%%%s: %s\n", target, limit_valid ? " charge limit" : "", estimate != "" ? "approximately " estimate : "unavailable"
            } else printf "Time to empty: %s\n", estimate != "" ? "approximately " estimate : "unavailable"
        }

        if (valid(power, 1000000000000)) {
            watts = power / 1000000
            watts_valid = 1
        } else if (valid(current, 1000000000000) && positive(voltage)) {
            watts = current * voltage / 1000000000000
            watts_valid = 1
        }
        if (watts_valid) {
            if (watts > 0 && watts < 0.01) print "Battery power: <0.01 W"
            else printf "Battery power: %.2f W\n", watts
        } else print "Battery power: unavailable"

        if (positive(energy_full) && positive(energy_design))
            printf "Capacity health: %.1f%%\n", 100 * energy_full / energy_design
        else if (positive(charge_full) && positive(charge_design))
            printf "Capacity health: %.1f%%\n", 100 * charge_full / charge_design
        if (valid(cycles, 1000000000)) printf "Cycles: %.0f\n", cycles
        if (limit_valid) printf "Charge limit: %d%%\n", target
    }
')
progress=${snapshot%%$'\n'*}
body=${snapshot#*$'\n'}

escape_markup() {
    REPLY=$1
    REPLY=${REPLY//&/\&amp;}
    REPLY=${REPLY//</\&lt;}
    REPLY=${REPLY//>/\&gt;}
    REPLY=${REPLY//\"/\&quot;}
    REPLY=${REPLY//\'/\&apos;}
}
escape_markup "Battery — $battery"
summary=$REPLY
escape_markup "$body"
body=$REPLY
notification=(-a polybar-details -h string:x-dunst-stack-tag:polybar-battery -t 12000)
if [[ -n $progress ]]; then
    notification+=(-h "int:value:$progress")
fi
# A failed or unavailable notification service must not leave a click worker.
timeout 3 dunstify "${notification[@]}" -- "$summary" "$body"
