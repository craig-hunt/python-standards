#!/usr/bin/env bash
#
# Fixture tests for check-text-characters.sh. Fixtures come from printf
# escapes, so this file stays ASCII and passes the scan it tests.
set -euo pipefail
export LC_ALL=C
unset CDPATH

CHECK="$(cd -- "$(dirname -- "$0")" && pwd)/check-text-characters.sh"
readonly CHECK
readonly BANNED='banned character: em-dash, an invisible character, a curly quote, or an ellipsis character'
readonly CONNECTOR='en-dash outside a number range; use a comma and a conjunction'
readonly STRAY='stray byte-order mark inside the file'
readonly ENCODING='not UTF-8; save the file as UTF-8'
readonly NUL='NUL byte; save the file as plain UTF-8 text'
readonly DIRTY='one \xE2\x80\x94 two\n'

# Absolute, because every case changes directory. The checker keeps its scratch
# file here too.
WORK="$(cd -P -- "$(mktemp -d)" && pwd)"
readonly WORK
export TMPDIR="${WORK}"
trap 'cd /; chmod -R u+rwx -- "${WORK}"; rm -rf -- "${WORK}"' EXIT
failed=0

fresh() {
  cd -- "${WORK}"
  rm -rf -- "${WORK:?}/case"
  mkdir -- "${WORK}/case"
  cd -- "${WORK}/case"
}

# put FILE FORMAT writes the escapes in FORMAT, creating the directory.
put() {
  [[ "$1" != */* ]] || mkdir -p -- "${1%/*}"
  printf "$2" > "$1"
}

# at FILE LINE REASON is the finding printed for a file in the case directory.
at() {
  printf '  %q:%s: %s' "${WORK}/case/$1" "$2" "$3"
}

# expect LABEL STATUS OUTPUT ARGS... compares the status and every line
# printed. find promises no order, so both sides get sorted.
expect() {
  local label="$1" want="$2" output="$3" got=0 actual
  shift 3
  actual="$(bash "${CHECK}" "$@" 2>&1 < /dev/null)" || got=$?
  actual="$(sort <<< "${actual}")"
  output="$(sort <<< "${output}")"
  if [ "${got}" -ne "${want}" ] || [ "${actual}" != "${output}" ]; then
    failed=$((failed + 1))
    printf 'FAIL %s: wanted exit %s and\n%s\ngot exit %s and\n%s\n' "${label}" "${want}" "${output}" "${got}" "${actual}" >&2
  fi
}

found() {
  printf 'text character check failed, %s finding(s) across %s files.' "$1" "$2"
}

# The caller's locale must not matter. Without a UTF-8 one installed, this
# repeats the C case.
utf8="$(locale -a 2>/dev/null | grep -iE 'utf-?8$' | head -n 1 || true)"
fresh
put a.md 'caf\xC3\xA9 \xE4\xB8\xAD\none \xE2\x80\x94 two\ncaf\xE9\n'
export LC_ALL="${utf8:-C}"
expect 'a UTF-8 caller locale changes nothing' 1 "$(LC_ALL=C at a.md 2 "${BANNED}")
$(LC_ALL=C at a.md 3 "${ENCODING}")
$(found 2 1)" .
export LC_ALL=C

for character in '\xE2\x80\x94' '\xE2\x80\x8B' '\xE2\x80\x8C' '\xE2\x80\x8D' '\xE2\x81\xA0' '\xC2\xA0' '\xE2\x80\xAF' \
  '\xE2\x80\x89' '\xC2\xAD' '\xCD\x8F' '\xE2\x80\x98' '\xE2\x80\x99' '\xE2\x80\x9C' '\xE2\x80\x9D' '\xE2\x80\xA6'; do
  fresh
  put a.md "${character}\nplain\none ${character} two\n"
  expect "banned ${character}, alone and inside a line" 1 "$(at "a.md" 1 "${BANNED}")
$(at "a.md" 3 "${BANNED}")
$(found 2 1)" .
done

fresh
put a.md '\xEF\xBB\xBFcaf\xC3\xA9 \xE2\x82\xAC5 \xE4\xB8\xAD \xF0\x9F\x98\x80 \xF4\x8F\xBF\xBF \x01\npages 12\xE2\x80\x9315\n'
expect 'a leading byte-order mark, valid UTF-8, a 0x01 byte and a number range pass' 0 'text characters ok: 1 files scanned' .

fresh
put a.md '1\xE2\x80\x932\n1\xE2\x80\x932 \xE2\x80\x93 x\n5\xE2\x80\x93\n\xE2\x80\x935\n5\xE2\x80\x93x\nx\xE2\x80\x935\n'
expect 'an en-dash off a range is reported, beside a range too' 1 "$(at "a.md" 2 "${CONNECTOR}")
$(at "a.md" 3 "${CONNECTOR}")
$(at "a.md" 4 "${CONNECTOR}")
$(at "a.md" 5 "${CONNECTOR}")
$(at "a.md" 6 "${CONNECTOR}")
$(found 5 1)" .

fresh
put a.md '\xEF\xBB\xBF\xEF\xBB\xBFplain\n\xEF\xBB\xBFplain\nmid\xEF\xBB\xBFline\n'
expect 'a byte-order mark anywhere but the start is reported' 1 "$(at "a.md" 1 "${STRAY}")
$(at "a.md" 2 "${STRAY}")
$(at "a.md" 3 "${STRAY}")
$(found 3 1)" .

# Windows-1252, a cut sequence, above U+10FFFF, a surrogate, an overlong form.
for bytes in 'caf\xE9' 'cut \xE2\x80' '\xF4\x90\x80\x80' '\xED\xA0\x80' '\xC0\x80'; do
  fresh
  put a.md "plain\n${bytes}"
  expect "bytes ${bytes} are not UTF-8" 1 "$(at "a.md" 2 "${ENCODING}")
$(found 1 1)" .
done

fresh
put a.md "plain\na\\x00b ${DIRTY}${DIRTY}"
expect 'a NUL is reported and everything after it still gets read' 1 "$(at "a.md" 2 "${NUL}")
$(at "a.md" 2 "${BANNED}")
$(at "a.md" 3 "${BANNED}")
$(found 3 1)" .

# Each selected kind sits in a nested directory, so a shallow walk fails.
fresh
lines=''
count=0
for name in Dockerfile toolchain.Dockerfile Containerfile Jenkinsfile Makefile go.mod go.work CODEOWNERS .gitattributes \
  .gitignore .dockerignore .prettierignore .editorconfig .env.example a.md a.mdx a.txt a.astro a.ts a.tsx a.js a.mjs \
  a.jsx a.json a.yml a.yaml a.py a.rs a.go a.java TestResultsParser.cs a.sh a.ps1 a.sql a.toml a.ini a.cfg a.xml \
  a.csproj a.props a.targets a.html a.css; do
  put "one/two/three/${name}" "${DIRTY}"
  lines+="$(at "one/two/three/${name}" 1 "${BANNED}")"$'\n'
  count=$((count + 1))
done
put one/two/three/a.png "${DIRTY}"
expect 'every selected kind is read and no other' 1 "${lines}$(found "${count}" "${count}")" .

# Each skipped directory sits beside a file that must still be read. The locked
# directory fails the walk if a skipped directory gets entered.
fresh
for name in node_modules vendor target dist .git .astro mutants.out obj __pycache__ .venv carousels StrykerOutput \
  TestResults coverage pit-reports playwright-report .nyc_output htmlcov reports .idea .vscode bin/Debug bin/Release \
  cypress/videos cypress/screenshots old.backup-1; do
  put "one/two/${name}/a.md" "${DIRTY}"
  mkdir -- "one/two/${name}/locked"
  chmod 000 -- "one/two/${name}/locked"
done
put one/two/notes.backup-1.md "${DIRTY}"
lines=''
for name in kept.md bin/api.rs cypress/spec.ts; do
  put "one/two/${name}" "${DIRTY}"
  lines+="$(at "one/two/${name}" 1 "${BANNED}")"$'\n'
done
expect 'skipped directories stay out and their neighbors get read' 1 "${lines}$(found 3 3)" .
cd one/two
expect 'a bare cypress root skips its videos and screenshots' 1 "$(at "one/two/cypress/spec.ts" 1 "${BANNED}")
$(found 1 1)" cypress
expect 'a bare bin root skips its build output' 1 "$(at "one/two/bin/api.rs" 1 "${BANNED}")
$(found 1 1)" bin
cd bin
expect 'a scan from inside bin skips its build output' 1 "$(at "one/two/bin/api.rs" 1 "${BANNED}")
$(found 1 1)" .
cd -- "${WORK}/case"
chmod -R u+rwx .

fresh
put dist/a.md "${DIRTY}"
put -name/a.md "${DIRTY}"
put go.sum "${DIRTY}"
expect 'every root named gets scanned, and one that cannot be fails the run' 2 "$(at "dist/a.md" 1 "${BANNED}")
$(at "-name/a.md" 1 "${BANNED}")
  go.sum:1: ${BANNED}
not a file or directory: missing
not a file or directory: /dev/null
text character check failed on 2 read(s), so this run proves nothing about those files." dist missing /dev/null -name go.sum
fresh
put -/a.md "${DIRTY}"
expect 'a directory named - gets scanned' 1 "$(at "-/a.md" 1 "${BANNED}")
$(found 1 1)" -
fresh
put - "${DIRTY}"
expect 'a file named - gets scanned' 1 "  ./-:1: ${BANNED}
$(found 1 1)" -
expect 'no path is refused' 2 'usage: check-text-characters.sh PATH [PATH ...]'

# Git for Windows can refuse a link, or copy where one was asked for.
fresh
put real/notes.bin "${DIRTY}"
put real/a.md "${DIRTY}"
if ln -s notes.bin real/link.md 2>/dev/null && [ -L real/link.md ]; then
  expect 'a link stays out and the file beside it gets read' 1 "$(at "real/a.md" 1 "${BANNED}")
$(found 1 1)" real
fi
rm -f -- real/link.md
if ln -s real root 2>/dev/null && [ -L root ]; then
  expect 'a root that is a link gets scanned' 1 "$(at "real/a.md" 1 "${BANNED}")
$(found 1 1)" root
fi

fresh
put a.md 'plain\n'
failure="grep failed with status 2: $(printf '%q' "${WORK}/case/a.md")"
grep() { return 2; }
export -f grep
expect 'a failing grep fails the run' 2 "${failure}
${failure}
${failure}
${failure}
text character check failed on 4 read(s), so this run proves nothing about those files." .
grep() {
  echo '7:partial'
  return 2
}
export -f grep
expect 'a grep that fails after a match keeps the finding and fails the run' 2 "$(at a.md 7 "${BANNED}")
$(at a.md 7 "${CONNECTOR}")
$(at a.md 7 "${STRAY}")
$(at a.md 7 "${ENCODING}")
${failure}
${failure}
${failure}
${failure}
text character check failed on 4 read(s), so this run proves nothing about those files." .
unset -f grep
sed() {
  echo 'sed: disk full' >&2
  return 4
}
export -f sed
expect 'a failed copy fails the run and says why' 2 "sed: disk full
could not read or copy: $(printf '%q' "${WORK}/case/a.md")
text character check failed on 1 read(s), so this run proves nothing about those files." .
unset -f sed

# A Windows mount refuses a newline in a name.
fresh
if put $'docs\n/a.md' "${DIRTY}" 2>/dev/null; then
  put docs/a.md 'plain\n'
  expect 'a root ending in a newline is not its neighbor' 1 "$(at $'docs\n/a.md' 1 "${BANNED}")
$(found 1 1)" $'docs\n'
fi
fresh
put a.md "${DIRTY}"
if mkdir -- $'tmp\ndir' 2>/dev/null; then
  export TMPDIR="${WORK}/case/"$'tmp\ndir'
  expect 'a scratch path that holds a newline stays a path' 1 "$(at a.md 1 "${BANNED}")
$(found 1 1)" .
  export TMPDIR="${WORK}"
fi
fresh
if put $'a\nb.md' "${DIRTY}" 2>/dev/null; then
  expect 'a newline in a name stays one file and prints escaped' 1 "$(at $'a\nb.md' 1 "${BANNED}")
$(found 1 1)" .
fi

# Root and a Windows mount both ignore the mode.
fresh
put a.md 'plain\n'
put b.md "${DIRTY}"
chmod 000 a.md
if [ ! -r a.md ]; then
  mkdir -m 000 locked
  denied="$(find "${WORK}/case/locked" 2>&1 >/dev/null || true)"
  expect 'an unreadable file or directory fails the run and the rest gets read' 2 "${denied}
could not walk every path under: .
could not read or copy: $(printf '%q' "${WORK}/case/a.md")
$(at "b.md" 1 "${BANNED}")
text character check failed on 2 read(s), so this run proves nothing about those files." .
  expect 'a root that cannot be entered fails the run' 2 'could not walk every path under: locked
text character check failed on 1 read(s), so this run proves nothing about those files.' locked
fi

cd /
if [ "${failed}" -gt 0 ]; then
  printf '%s text character test(s) failed\n' "${failed}" >&2
  exit 1
fi
echo 'text character tests ok'
