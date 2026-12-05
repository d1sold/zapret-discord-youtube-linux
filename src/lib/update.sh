#!/usr/bin/env bash

# =============================================================================
# Автообновление: адаптер (git pull), стратегии Flowseal и nfqws2.
# Порядок: бэкап -> загрузка -> проверка nfqws2 --dry-run -> перезапуск сервиса ->
# проверка Discord/YouTube -> при поломке перебор стратегий -> иначе откат.
# =============================================================================

[[ -n "${_UPDATE_SH_LOADED:-}" ]] && return 0
_UPDATE_SH_LOADED=1

source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
source "$(dirname "${BASH_SOURCE[0]}")/download.sh"

FLOWSEAL_REPO="Flowseal/zapret-discord-youtube"
UPDATE_LOG="${BASE_DIR}/update.log"
UPDATE_BACKUP_DIR="${BASE_DIR}/.update-backup"
UPDATE_LOCK="/run/${SERVICE_NAME}-update.lock"

# Цели проверки: имя|url. Таймаут или пустой ответ = блок.
HEALTH_TARGETS=(
    "discord|https://discord.com/app"
    "discord-cdn|https://cdn.discordapp.com/embed/avatars/0.png"
    "youtube|https://www.youtube.com/"
)
# Через сколько секунд после старта проверять повторно: обход может
# отвалиться не сразу (например, при конфликте с TUN-VPN)
HEALTH_RECHECK_DELAY=30

ulog() {
    local msg="[$(date '+%Y-%m-%d %H:%M:%S')] $*"
    echo "$msg" >&2
    echo "$msg" >> "$UPDATE_LOG" 2>/dev/null || true
}

# Владелец папки проекта: файлы, созданные root-ом из таймера, отдаём ему
project_owner() { stat -c '%U' "$BASE_DIR"; }

fix_ownership() {
    local owner group
    owner=$(stat -c '%u' "$BASE_DIR"); group=$(stat -c '%g' "$BASE_DIR")
    [[ $EUID -eq 0 && "$owner" != 0 ]] || return 0
    chown -R "$owner:$group" "$REPO_DIR" "$BASE_DIR/user-lists" "$NFQWS2_PATH" \
        "$CONF_FILE" "$UPDATE_LOG" "$UPDATE_BACKUP_DIR" 2>/dev/null || true
}

as_owner() {
    local owner; owner=$(project_owner)
    if [[ $EUID -eq 0 && "$owner" != root ]]; then
        runuser -u "$owner" -- "$@"
    else
        "$@"
    fi
}

# -----------------------------------------------------------------------------
# Версии
# -----------------------------------------------------------------------------

installed_strategies_version() {
    grep -oP 'LOCAL_VERSION=\K[^"]+' "$REPO_DIR/service.bat" 2>/dev/null | head -1
}

installed_nfqws2_version() {
    "$NFQWS2_PATH" --version 2>/dev/null | grep -oP 'version \Kv[0-9]+(?:\.[0-9]+)+' | head -1
}

latest_release_tag() {
    local repo="$1" tag
    tag=$(curl -fsSL -m 15 "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null \
        | grep -oP '"tag_name":\s*"\K[^"]+' | head -1)
    if [[ -z "$tag" ]]; then
        # Запасной путь, если упёрлись в лимит API
        tag=$(git ls-remote --tags --sort=-v:refname "https://github.com/${repo}" 2>/dev/null \
            | grep -v '\^{}' | awk '{print $2}' | sed 's|refs/tags/||' | head -1)
    fi
    echo "$tag"
}

# 0, если $2 новее $1
version_newer() {
    [[ -n "$2" && "$1" != "$2" ]] || return 1
    [[ -z "$1" ]] && return 0
    [[ "$(printf '%s\n%s\n' "${1#v}" "${2#v}" | sort -V | tail -1)" == "${2#v}" ]]
}

# -----------------------------------------------------------------------------
# Проверка стратегий через nfqws2 --dry-run
# -----------------------------------------------------------------------------

# Выводит список стратегий, которые принимает nfqws2
validate_strategies() {
    local s path
    while IFS= read -r s; do
        path=$(get_strategy_path "$s")
        [[ -n "$path" ]] || continue
        if check_strategy "$path" >/dev/null 2>&1; then
            printf '%s\n' "$s"
        fi
    done < <(get_strategies)
}

# -----------------------------------------------------------------------------
# Проверка доступности
# -----------------------------------------------------------------------------

# Печатает имена целей, которые сейчас открываются
working_targets() {
    local t code
    for t in "${HEALTH_TARGETS[@]}"; do
        code=$(curl --noproxy '*' -s -o /dev/null -L --connect-timeout 4 --max-time 8 \
            -w '%{http_code}' "${t#*|}" 2>/dev/null)
        [[ -n "$code" && "$code" != "000" ]] && echo "${t%%|*}"
    done
}

# 0, если открываются все цели из $1 (через пробел). Пустой $1 = все цели.
targets_ok() {
    local need="$1" have t
    [[ -z "$need" ]] && need=$(printf '%s ' "${HEALTH_TARGETS[@]%%|*}")
    have=" $(working_targets | tr '\n' ' ') "
    for t in $need; do
        [[ "$have" == *" $t "* ]] || return 1
    done
}

# Проверка сразу после старта и повторно через HEALTH_RECHECK_DELAY
health_ok() {
    local need="$1"
    sleep 5
    targets_ok "$need" || return 1
    sleep "$HEALTH_RECHECK_DELAY"
    targets_ok "$need"
}

internet_ok() {
    curl -s -o /dev/null -m 8 https://github.com 2>/dev/null
}

# -----------------------------------------------------------------------------
# Сервис
# -----------------------------------------------------------------------------

_update_load_init() {
    [[ -n "${INIT_SYS:-}" ]] || source "$BASE_DIR/src/init-backends/init.sh" >/dev/null
}

service_active() {
    _update_load_init
    check_service_status >/dev/null 2>&1
    [[ $? -eq 2 ]]
}

service_restart() {
    _update_load_init
    restart_service >/dev/null 2>&1 && service_active &&
        pgrep -x "${1:-nfqws2}" >/dev/null
}

restart_previous_service() {
    local engine=nfqws
    [[ -f "$REPO_DIR/lua/blobs.lua" ]] && engine=nfqws2
    service_restart "$engine" || ulog "Резервная копия восстановлена, но сервис не запустился"
}

require_root() {
    [[ $EUID -eq 0 ]] || handle_error "Для установки обновления нужен root: sudo $0 update"
}

conf_strategy() { grep -oP '^strategy=\K.*' "$CONF_FILE" 2>/dev/null; }

set_conf_strategy() {
    sed -i "s/^strategy=.*/strategy=$1/" "$CONF_FILE"
}

# -----------------------------------------------------------------------------
# Бэкап и откат
# -----------------------------------------------------------------------------

backup_install() {
    local staging
    staging=$(mktemp -d "$BASE_DIR/.update-backup.XXXXXX") || return 1
    if (
        if [[ -d "$REPO_DIR" ]]; then
            cp -a "$REPO_DIR" "$staging/zapret-latest" || exit 1
        fi
        if [[ -x "$NFQWS2_PATH" ]]; then
            cp -a "$NFQWS2_PATH" "$staging/nfqws2" || exit 1
        fi
        if [[ -f "$CONF_FILE" ]]; then
            cp -a "$CONF_FILE" "$staging/conf.env" || exit 1
        fi
        touch "$staging/complete"
    ); then
        rm -rf -- "$UPDATE_BACKUP_DIR"
        mv -T -- "$staging" "$UPDATE_BACKUP_DIR" && return 0
    fi
    rm -rf -- "$staging"
    return 1
}

restore_install() {
    [[ -f "$UPDATE_BACKUP_DIR/complete" ]] || return 1
    rm -rf -- "$REPO_DIR"
    if [[ -d "$UPDATE_BACKUP_DIR/zapret-latest" ]]; then
        cp -a "$UPDATE_BACKUP_DIR/zapret-latest" "$REPO_DIR" || return 1
        local f
        for f in "$BASE_DIR/user-lists/"*; do
            [[ -f "$f" ]] && ln -f "$f" "$REPO_DIR/lists/" 2>/dev/null
        done
    fi
    if [[ -x "$UPDATE_BACKUP_DIR/nfqws2" ]]; then
        cp -a "$UPDATE_BACKUP_DIR/nfqws2" "$NFQWS2_PATH.tmp" &&
            mv -fT "$NFQWS2_PATH.tmp" "$NFQWS2_PATH" || return 1
    else
        rm -f -- "$NFQWS2_PATH" || return 1
    fi
    if [[ -f "$UPDATE_BACKUP_DIR/conf.env" ]]; then
        cp -a "$UPDATE_BACKUP_DIR/conf.env" "$CONF_FILE" || return 1
    fi
}

# -----------------------------------------------------------------------------
# Шаги обновления
# -----------------------------------------------------------------------------

# 0 = код адаптера обновился (нужен перезапуск обновлятора), 1 = нет
self_update() {
    as_owner git -C "$BASE_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
    as_owner git -C "$BASE_DIR" remote get-url origin >/dev/null 2>&1 || return 1
    if ! as_owner git -C "$BASE_DIR" diff --quiet HEAD 2>/dev/null; then
        ulog "Адаптер: есть локальные изменения в коде, git pull пропущен"
        return 1
    fi
    local before after
    before=$(as_owner git -C "$BASE_DIR" rev-parse HEAD)
    if ! as_owner git -C "$BASE_DIR" pull -q --ff-only 2>>"$UPDATE_LOG"; then
        ulog "Адаптер: git pull не удался (см. $UPDATE_LOG), продолжаю на текущей версии"
        return 1
    fi
    after=$(as_owner git -C "$BASE_DIR" rev-parse HEAD)
    [[ "$before" == "$after" ]] && return 1
    ulog "Адаптер обновлён: ${before:0:7} -> ${after:0:7}"
    return 0
}

install_strategies() {
    local tag="$1"
    ( INTERACTIVE_MODE=false; elevate() { "$@"; }; setup_repository "$tag" ) >/dev/null 2>&1 \
        && [[ -f "$REPO_DIR/service.bat" ]]
}

# Перебор стратегий: первая, при которой открываются цели из $1
search_strategy() {
    local need="$1"; shift
    local s
    for s in "$@"; do
        set_conf_strategy "$s"
        if service_restart && health_ok "$need"; then
            echo "$s"
            return 0
        fi
        ulog "  $s: не работает"
    done
    return 1
}

# -----------------------------------------------------------------------------
# Главная функция
# Опции: check_only force no_self no_search (true/false)
# -----------------------------------------------------------------------------
run_update() {
    local check_only="$1" force="$2" no_self="$3" no_search="$4"
    # service.sh работает с set -e; здесь коды возврата обрабатываются вручную
    set +e

    if ! internet_ok; then
        ulog "Нет доступа к github.com, обновление пропущено"
        return 1
    fi

    # 1. Сам адаптер
    if [[ "$no_self" != true && "$check_only" != true ]] && self_update; then
        fix_ownership
        ulog "Перезапускаю обновлятор на новой версии кода..."
        local args=(update --no-self)
        [[ "$force" == true ]] && args+=(--force)
        [[ "$no_search" == true ]] && args+=(--no-search)
        exec /usr/bin/env bash "$BASE_DIR/service.sh" "${args[@]}"
    fi

    # 2. Версии
    local cur_s cur_n new_s new_n need_s=false need_n=false
    cur_s=$(installed_strategies_version)
    cur_n=$(installed_nfqws2_version)
    new_s=$(latest_release_tag "$FLOWSEAL_REPO")
    new_n=$(latest_release_tag "$ZAPRET_REPO")
    [[ -n "$new_s" ]] || new_s="$MAIN_REPO_REV"
    [[ -n "$new_n" ]] || new_n="$ZAPRET_RECOMMENDED_VERSION"
    version_newer "$cur_s" "$new_s" && need_s=true
    version_newer "$cur_n" "$new_n" && need_n=true
    [[ -f "$REPO_DIR/lua/blobs.lua" ]] || need_s=true
    [[ "$force" == true && -n "$new_s" ]] && need_s=true

    echo "Стратегии Flowseal: установлено ${cur_s:-нет}, последняя ${new_s:-?}"
    echo "nfqws2:              установлено ${cur_n:-нет}, последняя ${new_n:-?}"

    if [[ "$need_s" != true && "$need_n" != true ]]; then
        ulog "Обновлений нет (Flowseal ${cur_s:-?}, nfqws2 ${cur_n:-?})"
        return 0
    fi
    [[ "$check_only" == true ]] && { echo "Доступно обновление. Установить: sudo $0 update"; return 0; }

    require_root

    # 3. Что работало до обновления: после обновления должно работать не хуже
    local was_active=false baseline="" old_strategy
    local gamefiltertcp=false gamefilterudp=false youtube_ws=ws-disorder
    old_strategy=$(conf_strategy)
    if [[ -f "$CONF_FILE" ]]; then
        load_config "$CONF_FILE"
    fi
    if service_active; then
        was_active=true
        baseline=$(working_targets | tr '\n' ' ')
        ulog "До обновления работает: ${baseline:-ничего} (стратегия ${old_strategy:-?})"
    fi

    # 4. Бэкап и установка
    backup_install || { ulog "Не удалось создать резервную копию"; return 1; }
    local ok=true
    if [[ "$need_n" == true ]]; then
        ulog "Загрузка nfqws2 $new_n..."
        download_nfqws "$new_n" || { ulog "Ошибка загрузки nfqws2"; ok=false; }
    fi
    if [[ "$ok" == true && "$need_s" == true ]]; then
        ulog "Загрузка стратегий Flowseal $new_s..."
        install_strategies "$new_s" || { ulog "Ошибка загрузки стратегий"; ok=false; }
    fi

    # 5. Проверка всех стратегий новым nfqws2
    local valid=()
    if [[ "$ok" == true ]]; then
        mapfile -t valid < <(validate_strategies)
        ulog "nfqws2 --dry-run: принято стратегий ${#valid[@]} из $(get_strategies | wc -l)"
        local candidate diagnostics
        for candidate in "$REPO_DIR"/general*.bat; do
            if ! diagnostics=$(check_strategy "$candidate" 2>&1); then
                ulog "Проверка Flowseal не пройдена: ${candidate##*/}"
                printf '%s\n' "$diagnostics" >> "$UPDATE_LOG"
                ok=false
            fi
        done
        [[ ${#valid[@]} -gt 0 ]] || ok=false
    fi

    if [[ "$ok" != true ]]; then
        ulog "Обновление не удалось, откат"
        restore_install || { ulog "Не удалось восстановить резервную копию"; return 1; }
        fix_ownership
        [[ "$was_active" == true ]] && restart_previous_service
        return 1
    fi

    # Текущая стратегия могла исчезнуть или перестать проходить проверку
    local strategy_valid=false s
    for s in "${valid[@]}"; do [[ "$s" == "$old_strategy" ]] && strategy_valid=true; done

    # 6. Сервис не запущен: проверять доступность нечем, просто оставляем обновление
    if [[ "$was_active" != true ]]; then
        if [[ -n "$old_strategy" && "$strategy_valid" != true ]]; then
            set_conf_strategy general.bat
            ulog "Стратегия $old_strategy заменена на general.bat"
        fi
        fix_ownership
        ulog "Обновлено: Flowseal ${cur_s:-?} -> $(installed_strategies_version), nfqws2 ${cur_n:-?} -> $(installed_nfqws2_version). Сервис не запущен, проверка доступности пропущена"
        return 0
    fi

    # 7. Перезапуск и проверка
    if [[ "$strategy_valid" == true ]]; then
        if service_restart && health_ok "$baseline"; then
            fix_ownership
            ulog "Обновлено: Flowseal ${cur_s:-?} -> $(installed_strategies_version), nfqws2 ${cur_n:-?} -> $(installed_nfqws2_version). Стратегия $old_strategy работает"
            return 0
        fi
        ulog "После обновления стратегия $old_strategy не работает"
    else
        ulog "Стратегии $old_strategy нет в новой версии"
    fi

    # 8. Подбор другой стратегии
    if [[ "$no_search" != true ]]; then
        local candidates=() found
        # Подбираем только из основных стратегий: кастомные (например, для Minecraft)
        # не рассчитаны на Discord/YouTube
        for s in "${valid[@]}"; do
            [[ "$s" != "$old_strategy" && "$s" == general* ]] && candidates+=("$s")
        done
        ulog "Подбор стратегии среди ${#candidates[@]} вариантов..."
        if found=$(search_strategy "$baseline" "${candidates[@]}"); then
            fix_ownership
            ulog "Обновлено: Flowseal ${cur_s:-?} -> $(installed_strategies_version), nfqws2 ${cur_n:-?} -> $(installed_nfqws2_version). Стратегия сменена: $old_strategy -> $found"
            return 0
        fi
    fi

    ulog "Ни одна стратегия новой версии не работает, откат к Flowseal ${cur_s:-?} / nfqws2 ${cur_n:-?}"
    restore_install || { ulog "Не удалось восстановить резервную копию"; return 1; }
    fix_ownership
    restart_previous_service
    return 1
}

# -----------------------------------------------------------------------------
# Таймер systemd
# -----------------------------------------------------------------------------

UPDATE_UNIT="${SERVICE_NAME}-update"

enable_update_timer() {
    [[ -d /run/systemd/system ]] || {
        echo "Таймер поддерживается только для systemd. Для других систем добавьте в cron root-а:"
        echo "  0 5 * * * /usr/bin/env bash $BASE_DIR/service.sh update"
        return 1
    }
    elevate tee "/etc/systemd/system/${UPDATE_UNIT}.service" >/dev/null <<EOF
[Unit]
Description=Zapret Discord YouTube auto-update
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
WorkingDirectory=$BASE_DIR
ExecStart=/usr/bin/env bash $BASE_DIR/service.sh update
EOF
    elevate tee "/etc/systemd/system/${UPDATE_UNIT}.timer" >/dev/null <<EOF
[Unit]
Description=Daily zapret auto-update check

[Timer]
OnCalendar=daily
RandomizedDelaySec=2h
Persistent=true

[Install]
WantedBy=timers.target
EOF
    elevate systemctl daemon-reload
    elevate systemctl enable --now "${UPDATE_UNIT}.timer"
    echo "Автообновление включено: проверка раз в сутки."
    echo "Лог: $UPDATE_LOG, журнал: journalctl -u ${UPDATE_UNIT}"
}

disable_update_timer() {
    elevate systemctl disable --now "${UPDATE_UNIT}.timer" 2>/dev/null
    elevate rm -f "/etc/systemd/system/${UPDATE_UNIT}.timer" "/etc/systemd/system/${UPDATE_UNIT}.service"
    elevate systemctl daemon-reload
    echo "Автообновление выключено."
}

update_timer_status() {
    if systemctl is-enabled --quiet "${UPDATE_UNIT}.timer" 2>/dev/null; then
        echo "Автообновление: включено"
        systemctl list-timers "${UPDATE_UNIT}.timer" --no-pager 2>/dev/null | sed -n 1,2p
    else
        echo "Автообновление: выключено (включить: $0 update --enable-timer)"
    fi
    [[ -f "$UPDATE_LOG" ]] && { echo; echo "Последние записи $UPDATE_LOG:"; tail -5 "$UPDATE_LOG"; }
}
