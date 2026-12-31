#!/usr/bin/env bash
#
# Fails when a file carries a character that marks machine drafting, a NUL, or
# bytes that are not UTF-8. The whole of each selected file counts, string
# literals and data included, not only its comments.
#
# The em-dash is banned outright and the en-dash is allowed only between
# digits, per the writing rules. The invisible characters belong to no rule
# because nobody types them deliberately: they arrive through copy and paste
# from a rendered page.
#
# This checks characters and nothing else. Anthropic's text watermark lives in
# word choice, so a clean run here says nothing at all about the watermark.
#
# grep -P stays out: the Git for Windows build refuses it under the C locale.
#
# Usage: check-text-characters.sh PATH [PATH ...]
set -uo pipefail

# The patterns match raw UTF-8 bytes, so every tool here reads bytes.
export LC_ALL=C
# With CDPATH set, cd prints the directory it picked.
unset CDPATH

# $'...' builds the bytes from escapes, so this file stays ASCII and passes
# its own scan. Em-dash, the zero-width family, the invisible spaces, the
# curly quotes, and the ellipsis character.
readonly BANNED=$'\xE2\x80\x94|\xE2\x80[\x8B-\x8D]|\xE2\x81\xA0|\xC2\xA0|\xE2\x80\xAF|\xE2\x80\x89|\xC2\xAD|\xCD\x8F|\xE2\x80[\x98\x99\x9C\x9D]|\xE2\x80\xA6'
readonly EN_DASH=$'\xE2\x80\x93'
readonly EN_DASH_CONNECTOR="(^|[^0-9])${EN_DASH}|${EN_DASH}([^0-9]|\$)"
readonly BOM=$'\xEF\xBB\xBF'
# A whole line of well-formed UTF-8: no overlong form, no surrogate, nothing
# above U+10FFFF.
readonly UTF8_LINE=$'([\x01-\x7F]|[\xC2-\xDF][\x80-\xBF]|\xE0[\xA0-\xBF][\x80-\xBF]|[\xE1-\xEC\xEE\xEF][\x80-\xBF]{2}|\xED[\x80-\x9F][\x80-\xBF]|\xF0[\x90-\xBF][\x80-\xBF]{2}|[\xF1-\xF3][\x80-\xBF]{3}|\xF4[\x80-\x8F][\x80-\xBF]{2})*'

WANT=(-name Dockerfile)
for name in '*.Dockerfile' Containerfile Jenkinsfile Makefile go.mod go.work CODEOWNERS .gitattributes .gitignore \
  .dockerignore .prettierignore .editorconfig .env.example; do
  WANT+=(-o -name "${name}")
done
for extension in md mdx txt astro ts tsx js mjs jsx json yml yaml py rs go java cs sh ps1 sql toml ini cfg xml csproj \
  props targets html css; do
  WANT+=(-o -name "*.${extension}")
done
# Generated output carries whatever characters its generator chose, and editor
# settings stay on one machine. Only the build output under bin is skipped,
# because Cargo keeps source in src/bin. A .backup- snapshot stays out whether
# it is a file or a directory.
SKIP=(-path '*/bin/Debug' -o -path '*/bin/Release' -o -path '*/cypress/videos' -o -path '*/cypress/screenshots' -o -name '*.backup-*')
for name in node_modules vendor target dist .git .astro mutants.out obj __pycache__ .venv carousels StrykerOutput \
  TestResults coverage pit-reports playwright-report .nyc_output htmlcov reports .idea .vscode; do
  SKIP+=(-o -name "${name}")
done

if [ "$#" -eq 0 ]; then
  echo 'usage: check-text-characters.sh PATH [PATH ...]' >&2
  exit 2
fi

COPY="$(mktemp)" || exit 2
readonly COPY
trap 'rm -f -- "${COPY}"' EXIT

scanned=0
findings=0
broke=0

# %q prints a control character in a name as an escape.
problem() {
  printf '%s: %q\n' "$1" "$2" >&2
  broke=$((broke + 1))
}

# show FILE REASON LINES... prints one finding for each line, which starts with
# its number.
show() {
  local file="$1" reason="$2" line
  shift 2
  for line in "$@"; do
    printf '  %q:%s: %s\n' "${file}" "${line%%:*}" "${reason}" >&2
    findings=$((findings + 1))
  done
}

report() {
  local file="$1" reason="$2" lines status=0
  shift 2
  mapfile -t lines < <(grep -naE "$@" -- "${COPY}")
  wait "$!" || status=$?
  # grep answers 1 for no match. Anything higher means grep itself failed,
  # which must not read as a clean file.
  if [ "${status}" -gt 1 ]; then
    problem "grep failed with status ${status}" "${file}"
  fi
  show "${file}" "${reason}" "${lines[@]}"
}

# Walks from the physical path, so the exclusions match however the caller
# spelled the root. Symbolic links below the root stay out.
walk() {
  cd -P -- "$1" 2>/dev/null \
    && find "${PWD}" -mindepth 1 \( "${SKIP[@]}" \) -prune -o -type f \( "${WANT[@]}" \) -print0
}

for root in "$@"; do
  # A lone dash means the last directory to cd.
  if [ "${root}" = - ]; then
    root=./-
  fi
  if [ -f "${root}" ]; then
    files=("${root}")
  elif [ -d "${root}" ]; then
    mapfile -d '' -t files < <(walk "${root}")
    # Whatever find did reach still gets scanned.
    wait "$!" || problem 'could not walk every path under' "${root}"
  else
    problem 'not a file or directory' "${root}"
    continue
  fi
  for file in "${files[@]}"; do
    scanned=$((scanned + 1))
    # One read gives both the copy and the lines that hold a NUL. A leading
    # byte-order mark records the encoding on purpose, so it comes off the copy.
    # Each NUL becomes a space there, because bash cannot hold one. The shell
    # opens both files, so no path reaches the sed program or its errors.
    mapfile -t nuls < <(
      { sed -n -e "1s/^${BOM}//" -e '/\x00/=' -e 's/\x00/ /g' -e 'w /dev/fd/3' 2>&4; } \
        3> "${COPY}" 4>&2 2>/dev/null < "${file}"
    )
    if ! wait "$!"; then
      problem 'could not read or copy' "${file}"
      continue
    fi
    show "${file}" 'NUL byte; save the file as plain UTF-8 text' "${nuls[@]}"
    report "${file}" 'banned character: em-dash, an invisible character, a curly quote, or an ellipsis character' -e "${BANNED}"
    report "${file}" 'en-dash outside a number range; use a comma and a conjunction' -e "${EN_DASH_CONNECTOR}"
    report "${file}" 'stray byte-order mark inside the file' -e "${BOM}"
    report "${file}" 'not UTF-8; save the file as UTF-8' -vx -e "${UTF8_LINE}"
  done
done

if [ "${broke}" -gt 0 ]; then
  echo "text character check failed on ${broke} read(s), so this run proves nothing about those files." >&2
  exit 2
fi
if [ "${findings}" -gt 0 ]; then
  echo "text character check failed, ${findings} finding(s) across ${scanned} files." >&2
  exit 1
fi
printf 'text characters ok: %s files scanned\n' "${scanned}"
