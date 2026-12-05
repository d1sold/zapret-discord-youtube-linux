#!/usr/bin/env bash

# =============================================================================
# Общие функции для всех скриптов zapret-discord-youtube-linux
# =============================================================================

# Guard: проверяем что файл не был уже загружен
[[ -n "${_COMMON_SH_LOADED:-}" ]] && return 0
_COMMON_SH_LOADED=1

# Подключаем константы
source "$(dirname "${BASH_SOURCE[0]}")/constants.sh"
source "$(dirname "${BASH_SOURCE[0]}")/strategy.sh"

# Флаг отладки (можно переопределить в скрипте)
DEBUG=${DEBUG:-false}

# -----------------------------------------------------------------------------
# Логирование
# -----------------------------------------------------------------------------

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

debug_log() {
    if $DEBUG; then
        echo "[DEBUG] $1"
    fi
}

handle_error() {
    log "Ошибка: $1"
    exit 1
}

show_error() {
    echo -e "\e[31mОшибка: $1\e[0m"
    read -p "Нажмите Enter для продолжения..."
}

# -----------------------------------------------------------------------------
# Проверка зависимостей
# -----------------------------------------------------------------------------

check_dependencies() {
    export PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin"
    local deps=("git" "grep" "sed" "curl")

    for dep in "${deps[@]}"; do
        if ! command -v "$dep" >/dev/null 2>&1; then
            handle_error "Не установлена утилита $dep"
        fi
    done

    # Проверяем наличие хотя бы одного бэкенда файрвола
    if ! command -v nft &>/dev/null && ! command -v iptables &>/dev/null; then
        handle_error "Не установлен nftables или iptables. Установите один из них."
    fi
}

# -----------------------------------------------------------------------------
# Работа с конфигурацией
# -----------------------------------------------------------------------------

# Проверка существования conf.env и обязательных полей
# Использование: if check_conf_file "$CONF_FILE"; then ...
check_conf_file() {
    local conf_file="${1:-$CONF_FILE}"

    if [[ ! -f "$conf_file" ]]; then
        return 1
    fi

    local required_fields=("interface" "gamefiltertcp" "gamefilterudp" "strategy")
    for field in "${required_fields[@]}"; do
        if ! grep -q "^${field}=[^[:space:]]" "$conf_file"; then
            return 1
        fi
    done

    # firewall_backend опционален — по умолчанию auto
    if ! grep -q "^firewall_backend=" "$conf_file"; then
        echo "firewall_backend=auto" >> "$conf_file"
    fi

    return 0
}

# Загрузка конфигурации из файла
load_config() {
    local conf_file="${1:-$CONF_FILE}"

    if [[ ! -f "$conf_file" ]]; then
        handle_error "Файл конфигурации $conf_file не найден"
    fi

    youtube_ws=ws-disorder
    gamefiltertcp_ports="$GAME_FILTER_PORTS"
    gamefilterudp_ports="$GAME_FILTER_PORTS"
    source "$conf_file"

    if [[ -z "$interface" ]] || [[ -z "$gamefiltertcp" ]] || [[ -z "$gamefilterudp" ]] || [[ -z "$strategy" ]]; then
        handle_error "Отсутствуют обязательные параметры в конфигурационном файле"
    fi

    # По умолчанию автоопределение бэкенда
    FIREWALL_BACKEND="${firewall_backend:-auto}"
}

# -----------------------------------------------------------------------------
# Управление nfqws
# -----------------------------------------------------------------------------

check_nfqws_status() {
    if pgrep -x 'nfqws2?' >/dev/null; then
        echo "Демоны nfqws запущены."
    else
        echo "Демоны nfqws не запущены."
    fi
}

# Остановка всех процессов nfqws
stop_nfqws() {
    elevate pkill -x 'nfqws2?' 2>/dev/null || true
}

# -----------------------------------------------------------------------------
# Работа со стратегиями
# -----------------------------------------------------------------------------

# Настройка репозитория со стратегиями
# Требует: REPO_DIR, REPO_URL, MAIN_REPO_REV, BASE_DIR, INTERACTIVE_MODE (опционально)
# Аргументы:
#   $1 - версия (коммит/тег/ветка), по умолчанию MAIN_REPO_REV
setup_repository() (
    local user_lists_dir="$BASE_DIR/user-lists"
    local version="${1:-$MAIN_REPO_REV}"
    local saved_ipset_mode="" tmp

    if [ -d "$REPO_DIR" ]; then
        # В интерактивном режиме спрашиваем подтверждение
        if [[ "${INTERACTIVE_MODE:-false}" == "true" ]]; then
            log "Обнаружен существующий репозиторий стратегий."
            read -p "Удалить существующий репозиторий и загрузить заново? [y/N]: " confirm
            if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
                log "Использование существующей версии репозитория."
                return 0
            fi
        fi

        # Сохраняем только пользовательские списки (*-user.txt). Остальные списки
        # берутся свежими из новой версии, иначе старые перезаписали бы новые.
        if [[ -d "$REPO_DIR/lists" ]]; then
            mkdir -p "$user_lists_dir"
            local f
            for f in "$REPO_DIR/lists"/*-user.txt; do
                [[ -f "$f" ]] || continue
                [[ "$f" -ef "$user_lists_dir/$(basename "$f")" ]] && continue
                log "Сохранение $(basename "$f")"
                cp -f "$f" "$user_lists_dir/"
            done
            # Запоминаем режим ipset (Loaded / Any / None), чтобы восстановить после обновления
            if grep -q "203.0.113.113/32" "$REPO_DIR/lists/ipset-all.txt" 2>/dev/null; then
                saved_ipset_mode="none"
            elif [[ -f "$REPO_DIR/lists/ipset-all.txt" && ! -s "$REPO_DIR/lists/ipset-all.txt" ]]; then
                saved_ipset_mode="any"
            elif [[ -s "$REPO_DIR/lists/ipset-all.txt" ]]; then
                saved_ipset_mode="loaded"
            fi
        fi
    fi

    tmp=$(mktemp -d "$BASE_DIR/.flowseal-download.XXXXXX") || return 1
    trap 'rm -rf -- "$tmp"' EXIT
    local destination="$REPO_DIR"
    local REPO_DIR="$tmp/strategies"
    log "Клонирование репозитория (версия: $version)..."

    # Проверяем, является ли версия хешем коммита (40 символов hex)
    if [[ "$version" =~ ^[0-9a-f]{40}$ ]]; then
        # Для хеша коммита клонируем весь репозиторий и делаем checkout
        git clone "$REPO_URL" "$REPO_DIR" || \
            handle_error "Ошибка при клонировании репозитория"

        cd "$REPO_DIR" || handle_error "Не удалось перейти в директорию $REPO_DIR"
        git checkout "$version" || \
            handle_error "Ошибка при переключении на коммит '$version'. Проверьте, что коммит существует."
        cd - > /dev/null
    else
        # Для тега или ветки используем shallow clone
        git clone --branch "$version" --depth 1 -- "$REPO_URL" "$REPO_DIR" || \
            handle_error "Ошибка при клонировании репозитория. Проверьте, что версия '$version' существует."
    fi

    rm -rf "$REPO_DIR/.git"
    bash "$BASE_DIR/src/rename_bat.sh" "$REPO_DIR" || handle_error "Ошибка при переименовании файлов"

    # Создаём пользовательские списки (только если в стратегиях есть директория lists)
    if [[ -d "$REPO_DIR/lists" ]]; then
        local user_lists_dir="$BASE_DIR/user-lists"
        mkdir -p "$user_lists_dir"

        # Создаем lists (touch не перезаписывает файлы если они существовали)
        touch "$user_lists_dir/ipset-exclude-user.txt"
        touch "$user_lists_dir/list-general-user.txt"
        touch "$user_lists_dir/list-exclude-user.txt"

        # Делаем файлы читаемыми для всех (nfqws запускается под nobody)
        chmod 644 "$user_lists_dir/ipset-exclude-user.txt"
        chmod 644 "$user_lists_dir/list-general-user.txt"
        chmod 644 "$user_lists_dir/list-exclude-user.txt"

        # Создаём хардлинки (не симлинки!) чтобы обойти проблемы с доступом к /home/user
        for file in "$user_lists_dir"/*; do
            ln -f "$file" "$REPO_DIR/lists/" 2>/dev/null || true
        done

        # Восстанавливаем режим ipset
        local ipset_file="$REPO_DIR/lists/ipset-all.txt"
        if [[ -n "$saved_ipset_mode" && -f "$ipset_file" ]]; then
            # Бэкап полного списка делаем только если в новой версии он лежит в ipset-all.txt
            # (в 1.10.x полный список уже поставляется в ipset-all.txt.backup)
            if [[ -s "$ipset_file" ]] && ! grep -q "203.0.113.113/32" "$ipset_file"; then
                cp -f "$ipset_file" "$ipset_file.backup"
            fi
            case "$saved_ipset_mode" in
                none) echo "203.0.113.113/32" > "$ipset_file" ;;
                any) : > "$ipset_file" ;;
                loaded)
                    [[ -s "$ipset_file.backup" ]] || handle_error "В Flowseal нет полного ipset"
                    cp -f "$ipset_file.backup" "$ipset_file" || return 1
                    ;;
            esac
            log "Режим ipset восстановлен: $saved_ipset_mode"
        fi
    fi
    if [[ ! -f "$REPO_DIR/general.bat" || ! -d "$REPO_DIR/lists" ]]; then
        handle_error "В загрузке Flowseal отсутствуют стратегии или списки"
    fi
    if [[ -e "$destination" ]]; then
        mv -T -- "$destination" "$tmp/previous" || return 1
    fi
    if ! mv -T -- "$REPO_DIR" "$destination"; then
        if [[ -e "$tmp/previous" ]] && ! mv -T -- "$tmp/previous" "$destination"; then
            trap - EXIT
            echo "Резервная копия стратегий осталась в $tmp/previous" >&2
        fi
        return 1
    fi
)

# Проверка и создание конфига (helper для install_service и desktop)
ensure_config_exists() {
    if ! check_conf_file; then
        read -p "Конфигурация отсутствует или неполная. Создать конфигурацию сейчас? (y/n): " answer
        if [[ $answer =~ ^[Yy]$ ]]; then
            create_conf_file
        else
            echo "Операция отменена."
            read -p "Нажмите Enter для продолжения..."
            return 0
        fi
        # Перепроверяем конфигурацию
        if ! check_conf_file; then
            show_error "Файл конфигурации всё ещё некорректен. Операция отменена."
            return 0
        fi
    fi
    return 0
}

# Получение списка доступных стратегий (имена файлов)
# Требует: REPO_DIR, CUSTOM_STRATEGIES_DIR
get_strategies() {
    {
        # Кастомные стратегии
        if [ -d "$CUSTOM_STRATEGIES_DIR" ]; then
            find "$CUSTOM_STRATEGIES_DIR" -maxdepth 1 -type f -name "*.bat" -printf "%f\n" 2>/dev/null
        fi
        # Стратегии из репозитория
        if [ -d "$REPO_DIR" ]; then
            find "$REPO_DIR" -maxdepth 1 -type f \( -name "general*.bat" -o -name "discord*.bat" \) -printf "%f\n" 2>/dev/null
        fi
    } | sort -u
}

# Вывод списка стратегий
show_strategies() {
    echo "Доступные стратегии:"
    echo
    get_strategies
}

# Валидация и нормализация названия стратегии
# Возвращает 0 и выводит нормализованное имя, или 1 при ошибке
normalize_strategy() {
    local requested="$1" candidate match insensitive=""
    while IFS= read -r candidate; do
        for match in "$requested" "$requested.bat" "general_$requested" "general_$requested.bat"; do
            if [[ "$candidate" == "$match" ]]; then
                printf '%s\n' "$candidate"
                return 0
            fi
            if [[ -z "$insensitive" && "${candidate,,}" == "${match,,}" ]]; then
                insensitive="$candidate"
            fi
        done
    done < <(get_strategies)
    [[ -n "$insensitive" ]] && printf '%s\n' "$insensitive"
}

# Интерактивный выбор стратегии
# Записывает результат в переменную $selected_strategy
select_strategy_interactive() {
    local strategies_list
    mapfile -t strategies_list < <(get_strategies)

    if [ ${#strategies_list[@]} -eq 0 ]; then
        handle_error "Не найдены файлы стратегий .bat"
    fi

    echo "Доступные стратегии:"
    select selected_strategy in "${strategies_list[@]}"; do
        if [ -n "$selected_strategy" ]; then
            log "Выбрана стратегия: $selected_strategy"
            return 0
        fi
        show_error "Неверный выбор. Попробуйте еще раз."
done
}

# Получение полного пути к файлу стратегии
# Возвращает путь к файлу или пустую строку если не найден
get_strategy_path() {
    local strategy="$1"

    if [[ -f "$REPO_DIR/lua/blobs.lua" && -f "$CUSTOM_STRATEGIES_DIR/zapret2/$strategy" ]]; then
        echo "$CUSTOM_STRATEGIES_DIR/zapret2/$strategy"
    elif [ -f "$CUSTOM_STRATEGIES_DIR/$strategy" ]; then
        echo "$CUSTOM_STRATEGIES_DIR/$strategy"
    elif [ -f "$REPO_DIR/$strategy" ]; then
        echo "$REPO_DIR/$strategy"
    else
        echo ""
    fi
}

start_nfqws() (
    cd "$REPO_DIR" || return 1
    local binary runtime_args=()
    binary=$(strategy_binary)
    strategy_runtime_args true || return 1
    log "Запуск $strategy_engine..."
    elevate "$binary" --daemon "${runtime_args[@]}" "${strategy_args[@]}"
)

# -----------------------------------------------------------------------------
# Основная функция запуска zapret
# -----------------------------------------------------------------------------

# Запуск zapret с указанной конфигурацией
# Использует глобальные переменные из conf.env: interface, gamefiltertcp, gamefilterudp, strategy
# Требует: REPO_DIR, NFQWS_PATH, STOP_SCRIPT
run_zapret() {
    local strategy_path backend
    strategy_path=$(get_strategy_path "$strategy")
    [[ -n "$strategy_path" ]] || handle_error "Стратегия $strategy не найдена"

    # Validate before replacing a running configuration.
    check_strategy "$strategy_path" >/dev/null || handle_error "Ошибка проверки стратегии $strategy"
    parse_bat_file "$strategy_path" || return 1
    if [[ ! "$interface" =~ ^[[:alnum:]_.@:-]{1,15}$ ]]; then
        handle_error "Некорректное имя сетевого интерфейса: $interface"
    fi
    backend=$(detect_firewall_backend) || return 1

    stop_nfqws
    firewall_clear
    log "Настройка $backend..."
    if ! firewall_setup "$tcp_ports" "$udp_ports" "$interface"; then
        firewall_clear
        handle_error "Ошибка при настройке $backend"
    fi
    if ! start_nfqws; then
        firewall_clear
        handle_error "Ошибка при запуске $strategy_engine"
    fi
    log "Настройка успешно завершена"
}
