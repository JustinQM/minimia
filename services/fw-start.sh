#!/usr/bin/env bash
set -euo pipefail

EGRESS_IF="${EGRESS_IF:-${TS_IF:-tailscale0}}"
HOST_FILE="${HOST_FILE:-/usr/bin/minimia/mia_ip.txt}"
PORTS_FILE="${PORTS_FILE:-/usr/bin/minimia/mia_ports.txt}"
TABLE="${TABLE:-minimia_nat}"

die() { echo "ERROR: $*" >&2; exit 1; }

need_root() {
    if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
        die "must run as root"
    fi
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

trim() {
    local s="${1:-}"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf "%s" "$s"
}

read_mia_ip() {
    [[ -r "$HOST_FILE" ]] || die "host file not readable: $HOST_FILE"
    local ip
    ip="$(head -n1 "$HOST_FILE" | tr -d ' \t\r\n')"
    [[ -n "$ip" ]] || die "empty IP in $HOST_FILE"
    printf "%s" "$ip"
}

ensure_ip_forward() {
    local ipf
    ipf="$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo 0)"
    if [[ "$ipf" != "1" ]]; then
        sysctl -w net.ipv4.ip_forward=1 >/dev/null
    fi
}

parse_ports() {
    [[ -r "$PORTS_FILE" ]] || die "ports file not readable: $PORTS_FILE"

    declare -gA TCP=()
    declare -gA UDP=()

    while IFS= read -r raw || [[ -n "${raw:-}" ]]; do
        raw="${raw%%#*}"
        raw="$(trim "$raw")"
        [[ -z "$raw" ]] && continue

        local proto port extra
        proto=""; port=""; extra=""
        read -r proto port extra <<<"$raw" || true
        proto="$(trim "${proto:-}")"
        port="$(trim "${port:-}")"

        [[ -n "$proto" && -n "$port" ]] || die "invalid line in $PORTS_FILE: '$raw'"
        proto="${proto,,}"

        [[ "$port" =~ ^[0-9]+$ ]] || die "invalid port '$port' in $PORTS_FILE"
        if (( port < 1 || port > 65535 )); then
            die "invalid port '$port' in $PORTS_FILE"
        fi

        case "$proto" in
            tcp)  TCP["$port"]=1 ;;
            udp)  UDP["$port"]=1 ;;
            both) TCP["$port"]=1; UDP["$port"]=1 ;;
            *)    die "invalid proto '$proto' in $PORTS_FILE" ;;
        esac
    done < "$PORTS_FILE"
}

apply_nft_nat() {
    need_cmd nft
    need_cmd sysctl
    need_cmd sort
    need_cmd paste

    local mia_ip
    mia_ip="$(read_mia_ip)"

    ensure_ip_forward
    parse_ports

    local tcp_list udp_list tcp_set udp_set
    tcp_list="$(printf "%s\n" "${!TCP[@]}" | sort -n | paste -sd, - || true)"
    udp_list="$(printf "%s\n" "${!UDP[@]}" | sort -n | paste -sd, - || true)"

    tcp_set=""; udp_set=""
    [[ -n "$tcp_list" ]] && tcp_set="{ $tcp_list }"
    [[ -n "$udp_list" ]] && udp_set="{ $udp_list }"

    if nft list table ip "$TABLE" >/dev/null 2>&1; then
        nft delete table ip "$TABLE"
    fi

    tmp="$(mktemp)"
    trap 'rm -f "$tmp"' EXIT

    {
        echo "table ip $TABLE {"
        echo "    chain prerouting  { type nat hook prerouting  priority dstnat; policy accept; }"
        echo "    chain postrouting { type nat hook postrouting priority srcnat; policy accept; }"
        echo "}"

        [[ -n "$tcp_set" ]] && echo "add rule ip $TABLE prerouting tcp dport $tcp_set dnat to $mia_ip"
        [[ -n "$udp_set" ]] && echo "add rule ip $TABLE prerouting udp dport $udp_set dnat to $mia_ip"

        echo "add rule ip $TABLE postrouting oifname \"$EGRESS_IF\" masquerade"
    } >"$tmp"

    nft -f "$tmp"

    echo "minimia: nftables NAT installed -> $mia_ip via $EGRESS_IF"
}

main() {
    need_root
    apply_nft_nat
}

main "$@"
