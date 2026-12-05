#!/usr/bin/env bash
# Диагностика: доходят ли пакеты до nfqws. Запуск: sudo ./diag.sh
[[ $EUID -eq 0 ]] || { echo "Запусти через sudo: sudo $0"; exit 1; }
exec > >(tee "$(dirname "$(realpath "$0")")/diag_result.txt") 2>&1
echo "== nfqws:"; pgrep -ax 'nfqws2?' | cut -c1-90 || echo "НЕ ЗАПУЩЕН"
echo "== таблица zapretunix:"; nft list table inet zapretunix 2>&1 | grep -E "chain|queue" || echo "ТАБЛИЦЫ НЕТ"
echo "== другие таблицы nft:"; nft list tables
q() { awk '$1==220{print "queue220: в очереди="$3" всего="$8" потеряно="$6"/"$7}' /proc/net/netfilter/nfnetlink_queue; }
echo "== очередь до:"; q
sudo -u "${SUDO_USER:-nobody}" curl -s -o /dev/null -m 5 -w "discord.com: %{http_code} tls=%{time_appconnect}\n" https://discord.com/app
echo "== очередь после:"; q
echo "== conntrack/sysctl:"; sysctl net.netfilter.nf_conntrack_tcp_be_liberal net.netfilter.nf_conntrack_checksum 2>/dev/null
