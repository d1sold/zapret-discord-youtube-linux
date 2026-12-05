#!/usr/bin/env bash

configured_value() {
    local value
    value=$(sed -n "s/^$1=//p" "$CONF_FILE" 2>/dev/null | tail -n1)
    printf '%s\n' "${value:-$2}"
}

valid_ports() {
    local ports="$1" interval first last
    local syntax='^[1-9][0-9]{0,4}(-[1-9][0-9]{0,4})?(,[1-9][0-9]{0,4}(-[1-9][0-9]{0,4})?)*$'
    local intervals=()
    [[ "$ports" =~ $syntax ]] || return 1
    IFS=, read -ra intervals <<< "$ports"
    for interval in "${intervals[@]}"; do
        first=${interval%-*} last=${interval#*-}
        (( first <= last && last <= 65535 )) || return 1
    done
}

# The Windows batch files are read as data. Never execute them or evaluate their arguments.
parse_bat_file() {
    local file="$1" command token tcp_game udp_game
    local start_pattern='winws(2?)\.exe"?[[:space:]]*'
    local argument_pattern='^("[^"]*"|[^"[:space:]])+'
    local profile=() discard=false

    command=$(tr -d '\r' < "$file" | awk '
        /^[[:space:]]*start[[:space:]].*winws2?\.exe/ { active=1; print; next }
        active && /^[[:space:]]*($|\^|--|%)/ { print; next }
        active { exit }
    ' | tr '\n' ' ') || return 1
    if [[ ! "$command" =~ $start_pattern ]]; then
        echo "Не найдена команда winws/winws2 в $file" >&2
        return 1
    fi

    strategy_engine="nfqws${BASH_REMATCH[1]}"
    command="${command#*"${BASH_REMATCH[0]}"}"
    command="${command//^/}"
    command="${command//%BIN%/bin/}"
    command="${command//%LISTS%/lists/}"
    command="${command//%LUA%/lua/}"
    tcp_game="" udp_game=""
    [[ "${gamefiltertcp:-false}" == true ]] && tcp_game="${gamefiltertcp_ports:-$GAME_FILTER_PORTS}"
    [[ "${gamefilterudp:-false}" == true ]] && udp_game="${gamefilterudp_ports:-$GAME_FILTER_PORTS}"
    if [[ -n "$tcp_game" ]] && ! valid_ports "$tcp_game"; then
        echo "Некорректный диапазон gamefiltertcp_ports: $tcp_game" >&2
        return 1
    fi
    if [[ -n "$udp_game" ]] && ! valid_ports "$udp_game"; then
        echo "Некорректный диапазон gamefilterudp_ports: $udp_game" >&2
        return 1
    fi
    command="${command//%GameFilterTCP%/$tcp_game}"
    command="${command//%GameFilterUDP%/$udp_game}"
    command="${command//%GameFilter%/${tcp_game:-$udp_game}}"

    local ws_mode="${youtube_ws:-ws-disorder}" ws_action="" ws_extra=""
    youtube_ws_active=false
    if [[ "$strategy_engine" == nfqws2 && "$command" == *%YoutubeWSProfile%* ]]; then
        case "$ws_mode" in
            disabled) ;;
            ws-fake)
                ws_extra="--blob=gz:0x00000000"
                ws_action="--lua-desync=fake:blob=gz:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:repeats=5 --lua-desync=multidisorder:pos=1,midsld:ip_id=zero"
                ;;
            ws-disorder) ws_action="--lua-desync=multidisorder:pos=1,midsld-1:ip_id=zero" ;;
            ws-disorder2) ws_action="--lua-desync=multidisorder:pos=1,sld+2,midsld+2,endhost-3:ip_id=zero" ;;
            *) echo "Неизвестный режим youtube_ws: $ws_mode" >&2; return 1 ;;
        esac
    fi
    if [[ -n "$ws_action" ]]; then
        youtube_ws_active=true
        # --wf-tcp-empty applies only to WinDivert. Linux queues the ACKs in the firewall.
        local ws_options="--ipcache-hostname=1 --lua-init=@lua/wssize-compensate.lua --lua-init=@lua/wssize-retry.lua $ws_extra"
        local ws_profile="--name=GooglevideoWS --filter-tcp=443 --hostlist-domains=googlevideo.com --payload=all --in-range=-s1 --lua-desync=wssize_first_retry --lua-desync=wssize_compensate --in-range=x --lua-desync=wssize:wsize=1:scale=1 --payload=tls_client_hello $ws_action --new"
        command="${command//%YoutubeWSOptions%/$ws_options}"
        command="${command//%YoutubeWSProfile%/$ws_profile}"
    else
        command="${command//%YoutubeWSOptions%/}"
        command="${command//%YoutubeWSProfile%/}"
    fi

    tcp_ports="" udp_ports="" strategy_args=()
    while command="${command#"${command%%[![:space:]]*}"}"; [[ -n "$command" ]]; do
        if [[ ! "$command" =~ $argument_pattern ]]; then
            echo "Незакрытые кавычки в $file" >&2
            return 1
        fi
        token="${BASH_REMATCH[0]}"
        command="${command#"$token"}"
        token="${token//\"/}"
        case "$token" in
            --wf-tcp=*|--wf-tcp-out=*) tcp_ports="${token#*=}"; tcp_ports="${tcp_ports%,}" ;;
            --wf-udp=*|--wf-udp-out=*) udp_ports="${token#*=}"; udp_ports="${udp_ports%,}" ;;
            --wf-l3=*) ;;
            --filter-tcp=|--filter-udp=) discard=true ;;
            --filter-tcp=*,|--filter-udp=*,) profile+=("${token%,}") ;;
            --new)
                if ! $discard && (( ${#profile[@]} )); then
                    strategy_args+=("${profile[@]}" --new)
                fi
                profile=()
                discard=false
                ;;
            --*)
                if [[ "$token" == *%*%* ]]; then
                    echo "Неизвестная переменная в $file: $token" >&2
                    return 1
                fi
                profile+=("$token")
                ;;
            *) echo "Неизвестный аргумент в $file: $token" >&2; return 1 ;;
        esac
    done
    if ! $discard; then
        strategy_args+=("${profile[@]}")
    fi
    if (( ${#strategy_args[@]} )) && [[ "${strategy_args[-1]}" == --new ]]; then
        unset 'strategy_args[-1]'
    fi
    if ! valid_ports "$tcp_ports" || ! valid_ports "$udp_ports" || (( ! ${#strategy_args[@]} )); then
        echo "Некорректные порты или пустая стратегия в $file" >&2
        return 1
    fi
}

strategy_binary() {
    case "$strategy_engine" in
        nfqws2) printf '%s\n' "$NFQWS2_PATH" ;;
        nfqws) printf '%s\n' "$NFQWS_PATH" ;;
    esac
}

strategy_runtime_args() {
    local privileged="$1" owner
    runtime_args=(--qnum="$NFT_QUEUE_NUM")
    if [[ "$strategy_engine" == nfqws2 ]]; then
        runtime_args+=(--fwmark="$NFT_MARK")
        if [[ "$privileged" == true ]]; then
            # The default UID cannot traverse a private home directory. Drop
            # to the checkout owner, who can already read the lists and Lua.
            owner=$(stat -c '%u:%g' "$BASE_DIR") || return 1
            if [[ "${owner%%:*}" != 0 ]]; then
                runtime_args+=(--uid="$owner")
            fi
        fi
    else
        runtime_args+=(--dpi-desync-fwmark="$NFT_MARK")
    fi
}

check_strategy() (
    local path="$1"
    parse_bat_file "$path" || return 1
    cd "$REPO_DIR" || return 1
    if [[ "$strategy_engine" == nfqws && -f "$REPO_DIR/lua/blobs.lua" ]]; then
        echo "Стратегия $path написана для zapret 1. Для Flowseal 2 нужна версия на Lua." >&2
        return 1
    fi
    local binary
    binary=$(strategy_binary)
    if [[ ! -x "$binary" ]]; then
        echo "Требуется $strategy_engine. Загрузите зависимости для выбранной версии Flowseal." >&2
        return 1
    fi
    local privileged=false runtime_args=()
    (( EUID == 0 )) && privileged=true
    strategy_runtime_args "$privileged" || return 1
    "$binary" --dry-run "${runtime_args[@]}" "${strategy_args[@]}"
)
