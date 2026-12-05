#!/usr/bin/env bash

# =============================================================================
# CLI: Управление стратегиями
# =============================================================================

# Справка для strategy
show_strategy_usage() {
    echo "Usage: $(basename "$0") strategy <command>"
    echo
    echo "Commands:"
    echo "    list        List available strategies"
    echo "    check NAME  Validate a strategy without changing firewall rules"
}

# Обработчик команды strategy
handle_strategy_command() {
    case "${1:-}" in
        list)
            show_strategies
            ;;
        check)
            local name path
            name=$(normalize_strategy "${2:-}") || { echo "Стратегия не найдена: ${2:-}" >&2; return 1; }
            path=$(get_strategy_path "$name")
            check_strategy "$path"
            ;;
        -h|--help|"")
            show_strategy_usage
            ;;
        *)
            echo "Unknown strategy command: $1"
            show_strategy_usage
            exit 1
            ;;
    esac
}
