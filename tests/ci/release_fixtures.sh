#!/usr/bin/env bash
# jlo_tool release (vm/tools/release.c): a project's program, its libraries,
# assets and licences gathered into a folder that runs on its own, with
# release.json and an archive.
set -euo pipefail

[[ $# -eq 3 ]] || { echo "usage: release_fixtures.sh <jlo_tool> <jello> <dir of test_native.jdll>" >&2; exit 2; }
JLO_TOOL="$1" JELLOVM="$2" NATIVE="$3/test_native.jdll"
# Absolute, as the checks run in the project.
JLO_TOOL="$(cd "$(dirname "${JLO_TOOL}")" && pwd)/$(basename "${JLO_TOOL}")"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${TMP}"' EXIT
unset JELLO_JDLL_PATH JELLO_ROOT

failures=0
fail() {
  echo "release_fixtures FAIL: $*" >&2
  failures=$((failures + 1))
}

# check NAME STATUS OUTPUT ARGS...: jlo_tool release ARGS, in the project,
# exits STATUS and prints OUTPUT.
check() {
  local name="$1" want_status="$2" want="$3" out status
  shift 3
  out="$(cd "${TMP}/app" && "${JLO_TOOL}" release "$@" 2>&1)" && status=0 || status=$?
  if [[ "${status}" != "${want_status}" || "${out}" != "${want}" ]]; then
    fail "${name}: expected status ${want_status} [${want}], got ${status} [${out}]"
  else
    echo "release_fixtures: ${name}"
  fi
}

case "$(uname -s)" in
  Darwin) os=macos ;;
  Linux) os=linux ;;
  *) echo "release_fixtures: unknown system $(uname -s)" >&2; exit 1 ;;
esac
case "$(uname -m)" in
  arm64 | aarch64) arch=arm64 ;;
  x86_64) arch=x64 ;;
  *) echo "release_fixtures: unknown processor $(uname -m)" >&2; exit 1 ;;
esac
NAME="twice-1.2.0-${os}-${arch}"
OUT="${TMP}/app/build/release"
REL="${OUT}/${NAME}"

# An installation, as the release finds Jello's licences beside it, and a project with assets,
# a licence, and the packages jelloc would pass, with theirs.
mkdir -p "${TMP}/sdk/bin" "${TMP}/sdk/licenses" "${TMP}/natives"
cp "${JELLOVM}" "${TMP}/sdk/bin/jello"
export JELLO_VM="${TMP}/sdk/bin/jello"
echo "Jello's licence" > "${TMP}/sdk/licenses/jello.txt"
cp "${NATIVE}" "${TMP}/natives/"
mkdir -p "${TMP}/app/build" "${TMP}/app/share/sub" "${TMP}/app/conf" "${TMP}/app/packages/lib" \
  "${TMP}/app/packages/deep" "${TMP}/app/packages/jello"
cat > "${TMP}/app/jello.json" <<'EOF'
{
  "name": "twice",
  "version": "1.2.0",
  "release": {
    "assets": ["README.md", "share", { "from": "conf/example.conf", "to": "etc/twice.conf" }]
  }
}
EOF
echo "read me" > "${TMP}/app/README.md"
echo "a" > "${TMP}/app/share/a.txt"
echo "b" > "${TMP}/app/share/sub/b.txt"
echo "hidden" > "${TMP}/app/share/.hidden"
echo "setting = 1" > "${TMP}/app/conf/example.conf"
echo "twice's licence" > "${TMP}/app/LICENSE"
echo "twice's other licence" > "${TMP}/app/COPYING"
echo "lib's licence" > "${TMP}/app/packages/lib/LICENSE.md"
echo "deep's licence" > "${TMP}/app/packages/deep/COPYING"
echo "a package named as Jello's licence is" > "${TMP}/app/packages/jello/LICENSE.txt"
"${JLO_TOOL}" asm "${ROOT}/tests/bytecode/jdll/bytes_twice.jlo.txt" -o "${TMP}/app/build/twice.jlo"
ARGS=(. build/twice.jlo --jdll-path "${TMP}/natives" --package packages/lib --package packages/deep
  --package packages/jello)

RELEASED="released ${NAME} in ./build/release, archived as ${NAME}.tar.gz"
check "a release" 0 "${RELEASED}" "${ARGS[@]}"
want="README.md
etc/twice.conf
jdll/test_native.jdll
licenses/deep
licenses/jello-LICENSE.txt
licenses/jello.txt
licenses/lib.md
licenses/twice
licenses/twice-LICENSE
release.json
share/a.txt
share/sub/b.txt
twice"
got="$(cd "${REL}" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)"
[[ "${got}" == "${want}" ]] || fail "the release's files: expected [${want}], got [${got}]"
[[ "$(cat "${REL}/licenses/lib.md")" == "lib's licence" ]] || fail "lib's licence is not lib.md"
# Licences that would take one name keep their own after the owner's, the first in order the plain one.
[[ "$(cat "${REL}/licenses/twice")" == "twice's other licence" &&
  "$(cat "${REL}/licenses/twice-LICENSE")" == "twice's licence" &&
  "$(cat "${REL}/licenses/jello.txt")" == "Jello's licence" ]] || fail "clashing licences were not kept apart"
[[ -x "${REL}/twice" ]] || fail "the program is not executable"
python3 - "${REL}" "${os}" "${arch}" <<'EOF' || fail "release.json does not describe the release"
import hashlib, json, os, sys
root, system, arch = sys.argv[1:]
record = json.load(open(os.path.join(root, "release.json")))
assert (record["name"], record["version"], record["os"], record["arch"]) == ("twice", "1.2.0", system, arch), record
assert record["jello"], record
files = {}
for top, _, names in os.walk(root):
    for name in names:
        path = os.path.join(top, name)
        files[os.path.relpath(path, root)] = hashlib.sha256(open(path, "rb").read()).hexdigest()
del files["release.json"]
assert record["files"] == files, (record["files"], files)
assert list(record["files"]) == sorted(record["files"]), list(record["files"])
EOF

# The archive holds the folder, its SHA-256 beside it, and the program runs from it alone.
listed="$(tar -tzf "${OUT}/${NAME}.tar.gz" | sed 's|/$||' | LC_ALL=C sort | tr '\n' ' ')"
[[ "${listed}" == *"${NAME}/twice "* && "${listed}" == *"${NAME}/jdll/test_native.jdll "* ]] ||
  fail "the archive holds [${listed}]"
(cd "${OUT}" && shasum -a 256 -c "${NAME}.tar.gz.sha256" >/dev/null) ||
  fail "the archive's SHA-256 is not beside it"
mkdir "${TMP}/elsewhere"
tar -xzf "${OUT}/${NAME}.tar.gz" -C "${TMP}/elsewhere"
out="$(cd / && env -i "${TMP}/elsewhere/${NAME}/twice" 2>&1)" || true
[[ "${out}" == 42001 ]] || fail "the released program, run alone: [${out}]"

# The libraries bundled are those of --jdll-path and the VM's own, never a stray copy beside the
# module, in the project or on JELLO_JDLL_PATH, which an executable built there would take.
mkdir -p "${TMP}/app/build/jdll" "${TMP}/stray"
for place in app/build/jdll app/build app stray; do
  cp "$(dirname "${JELLOVM}")/std.jdll" "${TMP}/${place}/test_native.jdll"
done
out="$(cd "${TMP}/app" && JELLO_JDLL_PATH="${TMP}/stray" "${JLO_TOOL}" release "${ARGS[@]}" 2>&1)" || fail "a release beside stray libraries: [${out}]"
cmp -s "${NATIVE}" "${REL}/jdll/test_native.jdll" || fail "a release bundled a stray library"
for place in app/build/jdll app/build app stray; do rm "${TMP}/${place}/test_native.jdll"; done

# A release again replaces the last, folder and archive.
touch "${REL}/stale"
check "a release again" 0 "${RELEASED}" "${ARGS[@]}"
[[ ! -e "${REL}/stale" ]] || fail "a release again keeps the last one's files"

# An archive that cannot be made releases nothing, and the last release stays as it was.
touch "${REL}/kept"
cp "${OUT}/${NAME}.tar.gz.sha256" "${TMP}/sum"
out="$(cd "${TMP}/app" && PATH="${TMP}/none" "${JLO_TOOL}" release "${ARGS[@]}" 2>&1)" && status=0 || status=$?
[[ "${status}" == 1 && "${out}" == *"cannot run tar"* ]] ||
  fail "an archive that cannot be made: expected status 1 and why, got ${status} [${out}]"
[[ -e "${REL}/kept" ]] && cmp -s "${TMP}/sum" "${OUT}/${NAME}.tar.gz.sha256" ||
  fail "an archive that could not be made replaced the last release"
[[ -z "$(find "${OUT}" -name '.*')" ]] || fail "an archive that could not be made left $(ls -A "${OUT}")"
rm "${REL}/kept"

# Where it goes, and no archive when jello.json says so.
sed -i.bak 's/"assets": \[/"archive": "none", "assets": [/' "${TMP}/app/jello.json"
check "--out, without an archive" 0 "released ${NAME} in ${TMP}/elsewhere/out" \
  "${ARGS[@]}" --out "${TMP}/elsewhere/out"
[[ -f "${TMP}/elsewhere/out/${NAME}/twice" && ! -e "${TMP}/elsewhere/out/${NAME}.tar.gz" ]] ||
  fail "--out with \"archive\": \"none\" made $(ls "${TMP}/elsewhere/out")"
# No archive leaves none of an earlier release beside the folder.
check "no archive again" 0 "released ${NAME} in ./build/release" "${ARGS[@]}"
[[ ! -e "${OUT}/${NAME}.tar.gz" && ! -e "${OUT}/${NAME}.tar.gz.sha256" ]] ||
  fail "a release without an archive left the last one's"

# Nothing is released when something is wrong, and the last release stays.
rm -rf "${OUT}"
manifest() {
  python3 - "${TMP}/app/jello.json" "$1" <<'EOF'
import json, sys
path, release = sys.argv[1:]
manifest = json.load(open(path))
manifest["release"] = json.loads(release)
json.dump(manifest, open(path, "w"))
EOF
}
ASSET="jlo_tool: ./jello.json: an asset is a path in the project, or {\"from\", \"to\"} with \"to\" a path in the release; each relative and without \"..\""
manifest '{"assets": ["missing.txt"]}'
check "a missing asset" 1 "jlo_tool: ./jello.json: asset ./missing.txt is not there" \
  "${ARGS[@]}"
manifest '{"assets": ["../outside"]}'
check "an asset outside the project" 1 "${ASSET}" "${ARGS[@]}"
manifest '{"assets": [{"from": "README.md", "to": "a/../../up"}]}'
check "an asset outside the release" 1 "${ASSET}" "${ARGS[@]}"
manifest "{\"assets\": [\"${TMP}/app/README.md\"]}"
check "an absolute asset" 1 "${ASSET}" "${ARGS[@]}"
manifest '{"assets": [{"to": "x"}]}'
check "an asset without from" 1 "${ASSET}" "${ARGS[@]}"
manifest '{"assets": "README.md"}'
check "assets not a list" 1 "jlo_tool: ./jello.json: \"assets\" must be a list" \
  "${ARGS[@]}"
manifest '{"assets": ["README.md", {"from": "LICENSE", "to": "README.md"}]}'
check "two assets in one place" 1 "jlo_tool: ./jello.json: the release already has README.md" \
  "${ARGS[@]}"
manifest '{"assets": [{"from": "README.md", "to": "licenses/jello.txt"}]}'
check "an asset in a licence's place" 1 "jlo_tool: ./jello.json: the release already has licenses/jello.txt" \
  "${ARGS[@]}"
manifest '{"assets": [{"from": "README.md", "to": "release.json"}]}'
check "an asset as release.json" 1 "jlo_tool: ./jello.json: the release already has release.json" \
  "${ARGS[@]}"
manifest '{"archive": "rar"}'
check "an unknown archive" 1 "jlo_tool: ./jello.json: \"archive\" must be \"tar.gz\", \"zip\" or \"none\"" \
  "${ARGS[@]}"
manifest '[]'
check "release not an object" 1 "jlo_tool: ./jello.json: \"release\" must be an object" \
  "${ARGS[@]}"
ln -s README.md "${TMP}/app/linked"
manifest '{"assets": ["linked"]}'
check "a linked asset" 1 "jlo_tool: ./linked is a symbolic link, which is not copied" \
  "${ARGS[@]}"
manifest '{}'
out="$(cd "${TMP}/app" && "${JLO_TOOL}" release . build/twice.jlo 2>&1)" && status=0 || status=$?
[[ "${status}" == 1 && "${out}" == *"cannot find test_native.jdll"* ]] ||
  fail "a program without its library: expected status 1 and the load error, got ${status} [${out}]"
[[ ! -e "${OUT}/${NAME}" ]] || fail "a failed release was published"
leftovers="$(find "${OUT}" "${TMP}/elsewhere/out" -name '.*' 2>/dev/null)"
[[ -z "${leftovers}" ]] || fail "failed releases left [${leftovers}]"

# Warnings, when a licence is missing, release still.
rm "${TMP}/app/LICENSE" "${TMP}/app/COPYING" "${TMP}/app/packages/deep/COPYING" "${TMP}/sdk/licenses/jello.txt"
rmdir "${TMP}/sdk/licenses"
check "missing licences warn" 0 "jlo_tool: warning: ${JELLO_VM} has no licenses/ beside its directory, so the release has none of Jello's
jlo_tool: warning: twice has no licence file (LICENSE, LICENCE or COPYING) for the release
jlo_tool: warning: deep has no licence file (LICENSE, LICENCE or COPYING) for the release
${RELEASED}" "${ARGS[@]}"

USAGE="usage: jlo_tool release ROOT MODULE [--jdll-path DIRS] [--package DIR]... [--out DIR]"
check "no module" 2 "${USAGE}" .
check "an unknown option" 2 "${USAGE}" . build/twice.jlo --frobnicate
check "a third argument" 2 "${USAGE}" . build/twice.jlo extra
check "--package without a directory" 2 "${USAGE}" . build/twice.jlo --package

if [[ ${failures} -gt 0 ]]; then
  echo "release_fixtures: ${failures} failure(s)" >&2
  exit 1
fi
echo "release_fixtures: passed"
