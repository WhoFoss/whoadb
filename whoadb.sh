#!/usr/bin/env bash

#==================
# CONFIGURATION

readonly DEFAULT_PORT=5555
readonly SUBNET="192.168.3"
readonly SCAN_FIRST=1
readonly SCAN_LAST=30
readonly SCAN_JOBS=20
readonly CONNECT_TRIES=20

readonly RED="\033[1;31m"
readonly GREEN="\033[1;32m"
readonly BLUE="\033[1;34m"
readonly RESET="\033[0m"

#==================
# MESSAGES

msg_ok()   { echo -e "${GREEN}[✔] $*${RESET}"; }
msg_err()  { echo -e "${RED}[✖] $*${RESET}"; }
msg_info() { echo -e "${BLUE}[${GREEN}●${BLUE}] $*${RESET}"; }

#==================
# SIGNALS

on_interrupt() {
    echo
    msg_err "Interrupted."
    exit 0
}

#==================
# DEPENDENCIES

check_dependencies() {
    local dep
    for dep in adb nc; do
        if ! command -v "$dep" &>/dev/null; then
            msg_err "$dep is required."
            exit 1
        fi
    done
}

#==================
# VALIDATION

valid_ip() {
    local ip=$1 octet
    local -a octets

    [[ $ip =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1

    IFS='.' read -r -a octets <<< "$ip"
    for octet in "${octets[@]}"; do
        (( octet >= 0 && octet <= 255 )) || return 1
    done
}

# Accepts "IP" or "IP:PORT" and stores the result in TARGET.
# Returns 1 on error instead of exiting, since the original exit
# inside a $(...) subshell did not actually stop the script.
parse_target() {
    local input=$1 ip port

    if [[ $input == *:* ]]; then
        ip=${input%%:*}
        port=${input##*:}
    else
        ip=$input
        port=$DEFAULT_PORT
    fi

    if ! valid_ip "$ip"; then
        msg_err "Invalid IP."
        return 1
    fi
    if [[ ! $port =~ ^[0-9]+$ ]]; then
        msg_err "Invalid port."
        return 1
    fi

    TARGET="${ip}:${port}"
}

#==================
# CONNECTION

connect_device() {
    local target=$1 state i

    msg_info "Connecting to ${RED}${target}${RESET}"

    for (( i = 1; i <= CONNECT_TRIES; i++ )); do
        adb connect "$target" >/dev/null 2>&1

        state=$(adb devices | awk -v tgt="$target" '$1 == tgt {print $2}')

        case $state in
            device)
                msg_ok "Device authorized."
                adb -s "$target" shell
                exit 0
                ;;
            unauthorized)
                msg_err "Unauthorized."
                exit 1
                ;;
            offline)
                msg_err "Device offline."
                exit 1
                ;;
        esac

        sleep 0.5
    done

    msg_err "Connection failed."
    exit 1
}

#==================
# SCAN

# Exported so it can be called from bash -c inside xargs.
scan_host() {
    local ip=$1
    nc -w 1 -z "$ip" "$DEFAULT_PORT" 2>/dev/null && echo "$ip"
}

find_open_hosts() {
    local i
    for (( i = SCAN_FIRST; i <= SCAN_LAST; i++ )); do
        echo "$i"
    done | xargs -P "$SCAN_JOBS" -I{} bash -c 'scan_host "$SUBNET.{}"'
}

auto_scan() {
    local found ip

    msg_info "Scanning ${RED}${SUBNET}.0/24${BLUE} on port ${RED}${DEFAULT_PORT}${BLUE}...${RESET}"

    found=$(find_open_hosts)

    if [[ -z $found ]]; then
        msg_err "No host found."
        exit 1
    fi

    for ip in $found; do
        msg_ok "Open port on ${RED}${ip}${RESET}"
        connect_device "${ip}:${DEFAULT_PORT}"
    done
}

#==================
# MAIN

main() {
    trap on_interrupt INT

    check_dependencies

    if [[ $1 == "-ip" && -n $2 ]]; then
        parse_target "$2" || exit 1
        connect_device "$TARGET"
    else
        auto_scan
    fi
}

export -f scan_host
export DEFAULT_PORT SUBNET

main "$@"
