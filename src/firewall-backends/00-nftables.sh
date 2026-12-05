[[ -n "${_NFTABLES_BACKEND_LOADED:-}" ]] && return 0
_NFTABLES_BACKEND_LOADED=1

backend_check() {
    command -v nft &>/dev/null
}

backend_setup() {
    local tcp_ports="$1" udp_ports="$2" interface="$3"
    local tcp_out=6 tcp_in=3 udp_out=6
    local output=() input=()
    if [[ "${strategy_engine:-}" == nfqws2 ]]; then
        tcp_out=20 tcp_in=10 udp_out=5
    fi
    if [[ -n "$interface" && "$interface" != any ]]; then
        output=(oifname "\"$interface\"")
        input=(iifname "\"$interface\"")
    fi

    # Submit the complete table as one transaction.
    local rules="
add table $NFT_TABLE
add chain $NFT_TABLE $NFT_CHAIN { type filter hook postrouting priority mangle; }
add chain $NFT_TABLE $NFT_CHAIN_PRE { type filter hook prerouting priority filter; }
add rule $NFT_TABLE $NFT_CHAIN ${output[*]} meta mark & $NFT_MARK == 0 tcp dport { $tcp_ports } ct original packets 1-$tcp_out queue num $NFT_QUEUE_NUM bypass comment \"$NFT_RULE_COMMENT\"
add rule $NFT_TABLE $NFT_CHAIN ${output[*]} meta mark & $NFT_MARK == 0 udp dport { $udp_ports } ct original packets 1-$udp_out queue num $NFT_QUEUE_NUM bypass comment \"$NFT_RULE_COMMENT\"
add rule $NFT_TABLE $NFT_CHAIN_PRE ${input[*]} meta mark & $NFT_MARK == 0 tcp sport { $tcp_ports } ct reply packets 1-$tcp_in queue num $NFT_QUEUE_NUM bypass comment \"$NFT_RULE_COMMENT\""
    if [[ "${strategy_engine:-}" == nfqws2 ]]; then
        rules+=$'\n'"add rule $NFT_TABLE $NFT_CHAIN_PRE ${input[*]} meta mark & $NFT_MARK == 0 udp sport { $udp_ports } ct reply packets 1-3 queue num $NFT_QUEUE_NUM bypass"
    fi
    if [[ "${youtube_ws_active:-false}" == true ]]; then
        rules+=$'\n'"add rule $NFT_TABLE $NFT_CHAIN ${output[*]} meta mark & $NFT_MARK == 0 tcp dport 443 tcp flags & ack == ack ct original packets > $tcp_out queue num $NFT_QUEUE_NUM bypass"
    fi
    elevate nft -f - <<< "$rules"
}

backend_clear() {
    if elevate nft list table "$NFT_TABLE" >/dev/null 2>&1; then
        elevate nft delete table "$NFT_TABLE"
    fi
}
