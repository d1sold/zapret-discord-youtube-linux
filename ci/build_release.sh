#!/usr/bin/env bash
# =============================================================================
# Сборка релизного архива: исходники из HEAD + стратегии Flowseal + nfqws.
# Перед упаковкой все стратегии general* проверяются через nfqws --dry-run.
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
    NFQWS_PATH="$PWD/nfqws"
source src/lib/elevate.sh
source src/lib/update.sh
elevate() { "$@"; }
UPDATE_LOG=/dev/null

echo "Стратегии Flowseal $MAIN_REPO_REV..."
INTERACTIVE_MODE=false setup_repository "$MAIN_REPO_REV" >/dev/null
[[ -f "$REPO_DIR/service.bat" ]] || { echo "Стратегии не загрузились"; exit 1; }

echo "nfqws $ZAPRET_RECOMMENDED_VERSION..."
download_nfqws "$ZAPRET_RECOMMENDED_VERSION" >/dev/null
"$NFQWS_PATH" --version | head -1

echo "Проверка стратегий через nfqws --dry-run..."
set +e
mapfile -t all < <(get_strategies | grep '^general')
mapfile -t ok < <(validate_strategies | grep '^general')
set -e
echo "Принято: ${#ok[@]} из ${#all[@]}"
if [[ ${#ok[@]} -ne ${#all[@]} ]]; then
    echo "Не прошли проверку:"
    comm -23 <(printf '%s\n' "${all[@]}" | sort) <(printf '%s\n' "${ok[@]}" | sort)
    exit 1
fi

chmod +x nfqws service.sh quick_tune.sh diag.sh
ARCHIVE="$OUT_DIR/${NAME}-${TAG}-${ARCH}.tar.gz"
tar -czf "$ARCHIVE" -C "$WORK" "$NAME"
echo "Архив: $ARCHIVE"
# Для GitHub Actions: сколько стратегий проверено
[[ -n "${GITHUB_OUTPUT:-}" ]] && echo "strategies=${#ok[@]}" >> "$GITHUB_OUTPUT"
exit 0
