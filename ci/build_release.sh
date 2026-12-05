#!/usr/bin/env bash
# =============================================================================
# Сборка релизного архива: исходники из HEAD + стратегии Flowseal + nfqws2.
# Перед упаковкой все стратегии general* проверяются через nfqws2 --dry-run.
# Usage: ci/build_release.sh <tag> <out_dir>
# =============================================================================
set -euo pipefail

TAG="${1:?tag}"
OUT_DIR="$(realpath "${2:?out_dir}")"
ROOT="$(realpath "$(dirname "$0")/..")"
NAME="zapret-discord-youtube-linux"
ARCH="$(uname -m)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/$NAME" "$OUT_DIR"
git -C "$ROOT" archive HEAD | tar -x -C "$WORK/$NAME"
cd "$WORK/$NAME"

export HOME_DIR_PATH="$PWD" BASE_DIR="$PWD" CONF_FILE="$PWD/conf.env" \
    CUSTOM_STRATEGIES_DIR="$PWD/custom-strategies" REPO_DIR="$PWD/zapret-latest" \
    NFQWS2_PATH="$PWD/nfqws2"
source src/lib/elevate.sh
source src/lib/update.sh
elevate() { "$@"; }
UPDATE_LOG=/dev/null

echo "Стратегии Flowseal $MAIN_REPO_REV..."
INTERACTIVE_MODE=false setup_repository "$MAIN_REPO_REV" >/dev/null
[[ -f "$REPO_DIR/service.bat" ]] || { echo "Стратегии не загрузились"; exit 1; }

echo "nfqws2 $ZAPRET_RECOMMENDED_VERSION..."
download_nfqws "$ZAPRET_RECOMMENDED_VERSION" >/dev/null
"$NFQWS2_PATH" --version | head -1

echo "Проверка стратегий через nfqws2 --dry-run..."
mapfile -t all < <(get_strategies)
(( ${#all[@]} > 0 ))
for youtube_ws in disabled ws-fake ws-disorder ws-disorder2; do
    for flags in off tcp udp both; do
        gamefiltertcp=false gamefilterudp=false
        [[ "$flags" == tcp || "$flags" == both ]] && gamefiltertcp=true
        [[ "$flags" == udp || "$flags" == both ]] && gamefilterudp=true
        for strategy in "${all[@]}"; do
            path=$(get_strategy_path "$strategy")
            if ! check_strategy "$path" > validation.log 2>&1; then
                echo "Проверка не пройдена: $strategy (YouTube WS: $youtube_ws, GameFilter: $flags)"
                cat validation.log
                exit 1
            fi
        done
    done
done
rm -f validation.log
echo "Принято: ${#all[@]} стратегий во всех 16 комбинациях"
chmod +x nfqws2 service.sh quick_tune.sh diag.sh
ARCHIVE="$OUT_DIR/${NAME}-${TAG}-${ARCH}.tar.gz"
tar -czf "$ARCHIVE" -C "$WORK" "$NAME"
echo "Архив: $ARCHIVE"
# Для GitHub Actions: сколько стратегий проверено
[[ -n "${GITHUB_OUTPUT:-}" ]] && echo "strategies=${#all[@]}" >> "$GITHUB_OUTPUT"
exit 0
