#!/usr/bin/env bash

# =============================================================================
# CLI: Автообновление
# =============================================================================

show_update_usage() {
    echo "Usage: $(basename "$0") update [options]"
    echo
    echo "Обновляет адаптер (git pull), стратегии Flowseal и nfqws2 до последних версий."
    echo "Перед установкой всё проверяется через nfqws2 --dry-run, после — открываются ли"
    echo "Discord и YouTube. Если текущая стратегия перестала работать, подбирается другая;"
    echo "если не работает ни одна — откат к предыдущей версии."
    echo
    echo "Options:"
    echo "    --check           Только показать, есть ли обновления"
    echo "    --force           Переустановить стратегии, даже если версия та же"
    echo "    --no-self         Не обновлять код адаптера (git pull)"
    echo "    --no-search       Не подбирать стратегию, при поломке сразу откат"
    echo "    --enable-timer    Включить ежедневное автообновление (systemd)"
    echo "    --disable-timer   Выключить автообновление"
    echo "    --status          Статус автообновления и последние записи лога"
    echo "    -h, --help        Справка"
    echo
    echo "Examples:"
    echo "    $(basename "$0") update --check"
    echo "    sudo $(basename "$0") update"
    echo "    $(basename "$0") update --enable-timer"
}

handle_update_command() {
    local check_only=false force=false no_self=false no_search=false

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --check) check_only=true ;;
            --force) force=true ;;
            --no-self) no_self=true ;;
            --no-search) no_search=true ;;
            --enable-timer) enable_update_timer; return ;;
            --disable-timer) disable_update_timer; return ;;
            --status) update_timer_status; return ;;
            -h|--help) show_update_usage; return 0 ;;
            *) echo "Unknown option: $1"; show_update_usage; return 1 ;;
        esac
        shift
    done

    # Не даём двум обновлениям идти одновременно (таймер + ручной запуск)
    if [[ $EUID -eq 0 && "$check_only" != true ]]; then
        exec 9>"$UPDATE_LOCK"
        flock -n 9 || { echo "Обновление уже выполняется"; return 1; }
    fi

    run_update "$check_only" "$force" "$no_self" "$no_search"
}
