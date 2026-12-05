#!/usr/bin/env bash
# Быстрый перебор стратегий: Discord + YouTube.
# Запуск: sudo ./quick_tune.sh            — проверить все стратегии
#         sudo ./quick_tune.sh alt11 exp  — только указанные
# Сервис на время проверки останавливается и в конце запускается снова.

set -u
DIR="$(realpath "$(dirname "$0")")"
SVC="zapret_discord_youtube"
RESULTS="$DIR/quick_tune_results.txt"
# Интерфейс берём из conf.env (с TUN-VPN вроде Throne нужен физический, а не any)
IFACE=$(grep -oP "^interface=\K.*" "$DIR/conf.env" 2>/dev/null); IFACE=${IFACE:-any}

CONF_FILE="$DIR/conf.env"
source "$DIR/src/lib/strategy.sh"
YOUTUBE_WS=$(configured_value youtube_ws ws-disorder)

[[ $EUID -eq 0 ]] || { echo "Запусти через sudo: sudo $0 $*"; exit 1; }

# name|url — пустой ответ/таймаут = блок
TARGETS=(
    "discord.com|https://discord.com/app"
    "gateway|https://gateway.discord.gg/?v=10"
    "cdn|https://cdn.discordapp.com/embed/avatars/0.png"
    "media|https://media.discordapp.net/embed/avatars/1.png"
    "youtube|https://www.youtube.com/"
    "ytimg|https://i.ytimg.com/vi/jNQXAC9IVRw/maxresdefault.jpg"
)

check() {
    # успех = получен HTTP-ответ и тело скачано целиком за 8 с
    local out code size
    out=$(curl --noproxy '*' -s -o /dev/null -L --connect-timeout 4 --max-time 8 \
        -w '%{http_code} %{size_download}' "$1" 2>/dev/null) || return 1
    read -r code size <<<"$out"
    [[ "$code" != "000" ]]
}

if [[ $# -gt 0 ]]; then
    STRATS=("$@")
else
    mapfile -t STRATS < <("$DIR/service.sh" strategy list 2>/dev/null | grep '\.bat$')
fi

was_active=false
systemctl is-active --quiet "$SVC" && was_active=true
echo "Останавливаю сервис..."
systemctl stop "$SVC" 2>/dev/null
"$DIR/service.sh" kill >/dev/null 2>&1

cleanup() {
    [[ -n "${RUN_PID:-}" ]] && kill "$RUN_PID" 2>/dev/null && wait "$RUN_PID" 2>/dev/null
    "$DIR/service.sh" kill >/dev/null 2>&1
    if $was_active; then echo "Запускаю сервис обратно..."; systemctl start "$SVC"; fi
}
trap 'cleanup; exit 130' INT TERM

header=$(printf '%-32s' "стратегия"; for t in "${TARGETS[@]}"; do printf '%-12s' "${t%%|*}"; done)
echo; echo "$header"; : > "$RESULTS"; echo "$header" >> "$RESULTS"

for s in "${STRATS[@]}"; do
    "$DIR/service.sh" run -s "$s" -i "$IFACE" --youtube-ws "$YOUTUBE_WS" >/dev/null 2>&1 &
    RUN_PID=$!
    sleep 3
    if ! pgrep -x 'nfqws2?' >/dev/null; then
        line=$(printf '%-32s%s' "$s" "ядро не запустилось")
    else
        ok=0
        line=$(printf '%-32s' "$s")
        for t in "${TARGETS[@]}"; do
            if check "${t#*|}"; then line+=$(printf '%-12s' "OK"); ((ok++))
            else line+=$(printf '%-12s' "--"); fi
        done
        line+="  [$ok/${#TARGETS[@]}]"
    fi
    echo "$line"; echo "$line" >> "$RESULTS"
    pkill -P "$RUN_PID" -x sleep 2>/dev/null
    kill "$RUN_PID" 2>/dev/null; wait "$RUN_PID" 2>/dev/null; RUN_PID=""
    "$DIR/service.sh" kill >/dev/null 2>&1
    sleep 1
done

trap - INT TERM
cleanup
echo; echo "Результаты сохранены в $RESULTS"
echo "Выбрать стратегию: отредактируй strategy= в conf.env и: sudo systemctl restart $SVC"
