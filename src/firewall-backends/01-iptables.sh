[[ -n "${_IPTABLES_BACKEND_LOADED:-}" ]] && return 0
_IPTABLES_BACKEND_LOADED=1

backend_check() {
    command -v iptables &>/dev/null && command -v ip6tables &>/dev/null
}

# multiport accepts 15 entries per rule; a range counts as two.
add_port_rules() {
    local cmd="$1" chain="$2" protocol="$3" option="$4" ports="$5"
    shift 5
    local items=() batch offset
    IFS=, read -ra items <<< "$ports"
    for (( offset=0; offset<${#items[@]}; offset+=7 )); do
        batch=$(IFS=,; echo "${items[*]:offset:7}")
        elevate "$cmd" -t "$IPT_TABLE" -A "$chain" -p "$protocol" \
            -m multiport "$option" "$batch" "$@" || return 1
    done
}

backend_setup() {
    local tcp_ports="${1//-/:}" udp_ports="${2//-/:}" interface="$3"
    local tcp_out=6 tcp_in=3 udp_out=6 cmd
    local output=() input=()
    local mark=(-m mark '!' --mark "$NFT_MARK/$NFT_MARK")
    local queue=(-j NFQUEUE --queue-num "$NFT_QUEUE_NUM" --queue-bypass)
    local original=(-m connbytes --connbytes-dir original --connbytes-mode packets --connbytes)
    local reply=(-m connbytes --connbytes-dir reply --connbytes-mode packets --connbytes)
    if [[ "${strategy_engine:-}" == nfqws2 ]]; then
        tcp_out=20 tcp_in=10 udp_out=5
    fi
    if [[ -n "$interface" && "$interface" != any ]]; then
        output=(-o "$interface")
        input=(-i "$interface")
    fi

    for cmd in iptables ip6tables; do
        elevate "$cmd" -t "$IPT_TABLE" -N "$IPT_CHAIN" || return 1
        elevate "$cmd" -t "$IPT_TABLE" -N "$IPT_CHAIN_REPLY" || return 1
        add_port_rules "$cmd" "$IPT_CHAIN" tcp --dports "$tcp_ports" \
            "${output[@]}" "${original[@]}" "1:$tcp_out" "${mark[@]}" "${queue[@]}" || return 1
        add_port_rules "$cmd" "$IPT_CHAIN" udp --dports "$udp_ports" \
            "${output[@]}" "${original[@]}" "1:$udp_out" "${mark[@]}" "${queue[@]}" || return 1
        add_port_rules "$cmd" "$IPT_CHAIN_REPLY" tcp --sports "$tcp_ports" \
            "${input[@]}" "${reply[@]}" "1:$tcp_in" "${mark[@]}" "${queue[@]}" || return 1
        if [[ "${strategy_engine:-}" == nfqws2 ]]; then
            add_port_rules "$cmd" "$IPT_CHAIN_REPLY" udp --sports "$udp_ports" \
                "${input[@]}" "${reply[@]}" 1:3 "${mark[@]}" "${queue[@]}" || return 1
        fi
        if [[ "${youtube_ws_active:-false}" == true ]]; then
            elevate "$cmd" -t "$IPT_TABLE" -A "$IPT_CHAIN" "${output[@]}" \
                -p tcp --dport 443 --tcp-flags ACK ACK "${original[@]}" "$((tcp_out + 1)):" \
                "${mark[@]}" "${queue[@]}" || return 1
        fi
        elevate "$cmd" -t "$IPT_TABLE" -A POSTROUTING -j "$IPT_CHAIN" || return 1
        elevate "$cmd" -t "$IPT_TABLE" -A PREROUTING -j "$IPT_CHAIN_REPLY" || return 1
    done
}

backend_clear() {
    local cmd
    for cmd in iptables ip6tables; do
        elevate "$cmd" -t "$IPT_TABLE" -D POSTROUTING -j "$IPT_CHAIN" 2>/dev/null || true
        elevate "$cmd" -t "$IPT_TABLE" -F "$IPT_CHAIN" 2>/dev/null || true
        elevate "$cmd" -t "$IPT_TABLE" -X "$IPT_CHAIN" 2>/dev/null || true
        elevate "$cmd" -t "$IPT_TABLE" -D PREROUTING -j "$IPT_CHAIN_REPLY" 2>/dev/null || true
        elevate "$cmd" -t "$IPT_TABLE" -F "$IPT_CHAIN_REPLY" 2>/dev/null || true
        elevate "$cmd" -t "$IPT_TABLE" -X "$IPT_CHAIN_REPLY" 2>/dev/null || true
    done
}
