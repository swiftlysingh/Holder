#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT_PATH="${REPO_ROOT}/cards.xcodeproj"
PACKAGE_RESOLVED="${PROJECT_PATH}/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

ACTION="build"
SCHEME="cards"
CONFIGURATION="Debug"
DESTINATION=""
JOBS="${HOLDER_XCODE_JOBS:-6}"
DERIVED_DATA="${HOLDER_DERIVED_DATA_PATH:-${REPO_ROOT}/.build/DerivedData}"
CACHE_ROOT="${HOLDER_XCODE_CACHE_ROOT:-}"
CAS_LIMIT_SIZE="${HOLDER_CAS_LIMIT_SIZE:-20G}"
QUEUE_DIR="${AGENT_XCODE_QUEUE_DIR:-}"
QUEUE_MAX_CONCURRENT="${AGENT_XCODE_MAX_CONCURRENT:-1}"
QUEUE_TIMEOUT="${AGENT_XCODE_QUEUE_TIMEOUT:-1800}"
USE_QUEUE=1
if [[ "${AGENT_XCODE_NO_QUEUE:-0}" == "1" ]]; then
  USE_QUEUE=0
fi
ENABLE_CACHE=1
SHOW_TIMING=0
CACHE_REMARKS=0
QUIET=0
CLEAN_DERIVED_DATA=0
ALLOW_PACKAGE_RESOLUTION=0
ALL_TESTS=0
ALL_ARCHS=0
PARALLEL_TESTING=0
ONLY_TESTING=()
EXTRA_ARGS=()

usage() {
  cat <<'EOF'
Usage: Scripts/agent-build.sh [action] [options] [-- extra xcodebuild args]

Actions:
  build                 Compile Holder for iOS Simulator (default; no simulator boot)
  test                  Build and run unit tests (cardsTests by default)
  build-for-testing     Build app and tests for iOS Simulator without running tests
  test-without-building Run tests using existing build products
  resolve               Resolve SwiftPM packages into the shared cache

Options:
  --scheme <name>              Xcode scheme (default: cards)
  --configuration <cfg>        Debug, Beta, or Release (default: Debug)
  --destination <spec>         Explicit xcodebuild -destination value
  --only-testing <target/test> Restrict tests (repeatable; overrides default cardsTests)
  --all-tests                  Run all test targets in scheme (including any UI tests)
  --all-archs                  Build all simulator architectures (default: host arch only in Debug)
  --parallel-testing           Allow Xcode parallel test simulator clones
  --jobs <n>                   Max concurrent xcodebuild jobs (default: 6)
  --derived-data <path>        Worktree-local DerivedData path (default: <repo>/.build/DerivedData)
  --cache-root <path>          Shared CAS + SourcePackages root
  --no-cache                   Disable Xcode compilation caching (CAS)
  --queue-dir <path>           Shared cross-repo Xcode build queue directory
  --max-concurrent <n>         Max concurrent builds in the shared queue (default: 1)
  --queue-timeout <sec>        Seconds to wait for a queue slot; 0 disables timeout (default: 1800)
  --no-queue                   Bypass the shared cross-repo Xcode build queue
  --timing                     Pass -showBuildTimingSummary
  --cache-remarks              Emit COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES
  --quiet                      Pass -quiet to xcodebuild
  --clean-derived-data         Delete worktree-local DerivedData before running (keeps shared CAS/SPM)
  --allow-package-resolution   Allow SwiftPM network resolution / updates
  -h, --help                   Show this help

Environment overrides:
  HOLDER_XCODE_CACHE_ROOT
  HOLDER_DERIVED_DATA_PATH
  HOLDER_XCODE_JOBS
  HOLDER_CAS_LIMIT_SIZE
  HOLDER_SIMULATOR_DESTINATION
  AGENT_XCODE_QUEUE_DIR
  AGENT_XCODE_MAX_CONCURRENT
  AGENT_XCODE_QUEUE_TIMEOUT
  AGENT_XCODE_NO_QUEUE
EOF
}

require_value() {
  if [[ $# -lt 2 || -z "$2" ]]; then
    echo "Missing value for $1" >&2
    exit 2
  fi
}

if [[ $# -gt 0 ]]; then
  case "$1" in
    build|test|build-for-testing|test-without-building|resolve)
      ACTION="$1"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
  esac
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --scheme)
      require_value "$@"
      SCHEME="$2"
      shift 2
      ;;
    --configuration)
      require_value "$@"
      CONFIGURATION="$2"
      shift 2
      ;;
    --destination)
      require_value "$@"
      DESTINATION="$2"
      shift 2
      ;;
    --only-testing)
      require_value "$@"
      ONLY_TESTING+=("$2")
      shift 2
      ;;
    --all-tests)
      ALL_TESTS=1
      shift
      ;;
    --all-archs)
      ALL_ARCHS=1
      shift
      ;;
    --parallel-testing)
      PARALLEL_TESTING=1
      shift
      ;;
    --jobs)
      require_value "$@"
      JOBS="$2"
      shift 2
      ;;
    --derived-data)
      require_value "$@"
      DERIVED_DATA="$2"
      shift 2
      ;;
    --cache-root)
      require_value "$@"
      CACHE_ROOT="$2"
      shift 2
      ;;
    --no-cache)
      ENABLE_CACHE=0
      shift
      ;;
    --queue-dir)
      require_value "$@"
      QUEUE_DIR="$2"
      shift 2
      ;;
    --max-concurrent)
      require_value "$@"
      QUEUE_MAX_CONCURRENT="$2"
      shift 2
      ;;
    --queue-timeout)
      require_value "$@"
      QUEUE_TIMEOUT="$2"
      shift 2
      ;;
    --no-queue)
      USE_QUEUE=0
      shift
      ;;
    --timing)
      SHOW_TIMING=1
      shift
      ;;
    --cache-remarks)
      CACHE_REMARKS=1
      shift
      ;;
    --quiet)
      QUIET=1
      shift
      ;;
    --clean-derived-data)
      CLEAN_DERIVED_DATA=1
      shift
      ;;
    --allow-package-resolution)
      ALLOW_PACKAGE_RESOLUTION=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      if [[ $# -gt 0 ]]; then
        EXTRA_ARGS+=("$@")
      fi
      break
      ;;
    *)
      EXTRA_ARGS+=("$1")
      shift
      ;;
  esac
done

if [[ -z "${CACHE_ROOT}" ]]; then
  if [[ -d "/Volumes/Atlas/Developer" && -w "/Volumes/Atlas/Developer" ]]; then
    CACHE_ROOT="/Volumes/Atlas/Developer/XcodeCache"
  else
    CACHE_ROOT="${HOME}/Library/Caches/XcodeCache"
  fi
fi

if [[ "${USE_QUEUE}" -eq 1 ]]; then
  if [[ ! "${QUEUE_MAX_CONCURRENT}" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: --max-concurrent must be a positive integer (got '${QUEUE_MAX_CONCURRENT}')." >&2
    exit 2
  fi
  if [[ ! "${QUEUE_TIMEOUT}" =~ ^[0-9]+$ ]]; then
    echo "Error: --queue-timeout must be a non-negative integer (got '${QUEUE_TIMEOUT}')." >&2
    exit 2
  fi
fi

if [[ -z "${QUEUE_DIR}" ]]; then
  if [[ -d "/Volumes/Atlas/Developer" && -w "/Volumes/Atlas/Developer" ]]; then
    QUEUE_DIR="/Volumes/Atlas/Developer/XcodeCache/.xcode-build-queue"
  else
    QUEUE_DIR="${HOME}/Library/Caches/XcodeCache/.xcode-build-queue"
  fi
fi

CAS_PATH="${CACHE_ROOT}/CAS"
SOURCE_PACKAGES_DIR="${CACHE_ROOT}/SourcePackages/Holder"
SPM_STAMP_FILE="${SOURCE_PACKAGES_DIR}/.holder-package-resolved.sha256"
SPM_LOCK_DIR="${CACHE_ROOT}/.holder-spm-resolve.lock"

mkdir -p "${CAS_PATH}" "${SOURCE_PACKAGES_DIR}"

if [[ "${CLEAN_DERIVED_DATA}" -eq 1 && -d "${DERIVED_DATA}" ]]; then
  rm -rf "${DERIVED_DATA}"
fi
mkdir -p "${DERIVED_DATA}"

detect_simulator_destination() {
  if [[ -n "${HOLDER_SIMULATOR_DESTINATION:-}" ]]; then
    printf '%s\n' "${HOLDER_SIMULATOR_DESTINATION}"
    return 0
  fi

  local udid=""
  if command -v python3 >/dev/null 2>&1; then
    udid="$(xcrun simctl list devices available -j 2>/dev/null | python3 -c '
import json, re, sys

try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(0)

def runtime_version(runtime):
    m = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)(?:-(\d+))?", runtime)
    if not m:
        return (0, 0, 0)
    return tuple(int(x or 0) for x in m.groups())

named_iphones = []
type_iphones = []
for runtime, items in data.get("devices", {}).items():
    if "SimRuntime.iOS-" not in runtime:
        continue
    ver = runtime_version(runtime)
    for d in items:
        if not d.get("isAvailable"):
            continue
        name = d.get("name", "")
        dtype = d.get("deviceTypeIdentifier", "")
        if "iPhone" in name:
            named_iphones.append((ver, d))
        elif "iPhone" in dtype:
            type_iphones.append((ver, d))

def pick(candidates):
    if not candidates:
        return None
    booted = sorted(
        [(ver, d) for ver, d in candidates if d.get("state") == "Booted"],
        key=lambda x: x[0],
        reverse=True,
    )
    if booted:
        return booted[0][1]["udid"]
    ranked = sorted(candidates, key=lambda x: x[0], reverse=True)
    preferred = (
        "iPhone 18 Pro",
        "iPhone 18",
        "iPhone 17 Pro",
        "iPhone 17",
        "iPhone 17e",
        "iPhone 16 Pro",
        "iPhone 16",
    )
    for pref in preferred:
        for _, d in ranked:
            if d.get("name") == pref:
                return d["udid"]
    return ranked[0][1]["udid"]

chosen = pick(named_iphones) or pick(type_iphones)
if chosen:
    print(chosen)
' || true)"
  fi

  if [[ -n "${udid}" ]]; then
    printf 'platform=iOS Simulator,id=%s\n' "${udid}"
  else
    printf 'platform=iOS Simulator,name=iPhone 18 Pro\n'
  fi
}

if [[ -z "${DESTINATION}" ]]; then
  case "${ACTION}" in
    build|build-for-testing)
      DESTINATION="generic/platform=iOS Simulator"
      ;;
    test|test-without-building)
      DESTINATION="$(detect_simulator_destination)"
      ;;
    resolve)
      DESTINATION=""
      ;;
  esac
fi

RESOLVED_SHA=""
if [[ -f "${PACKAGE_RESOLVED}" ]]; then
  RESOLVED_SHA="$(shasum -a 256 "${PACKAGE_RESOLVED}" | awk '{print $1}')"
fi

acquire_spm_lock() {
  local attempts=0
  while ! mkdir "${SPM_LOCK_DIR}" 2>/dev/null; do
    attempts=$((attempts + 1))
    if [[ "${attempts}" -ge 5 && -f "${SPM_LOCK_DIR}/pid" ]]; then
      local lock_pid=""
      lock_pid="$(cat "${SPM_LOCK_DIR}/pid" 2>/dev/null || true)"
      if [[ "${lock_pid}" =~ ^[0-9]+$ ]] && ! kill -0 "${lock_pid}" 2>/dev/null; then
        rm -rf "${SPM_LOCK_DIR}" 2>/dev/null || true
        continue
      fi
    fi
    if [[ "${attempts}" -ge 300 ]]; then
      echo "Timed out waiting for SwiftPM resolve lock at ${SPM_LOCK_DIR}" >&2
      exit 1
    fi
    sleep 1
  done
  printf '%s\n' "$$" > "${SPM_LOCK_DIR}/pid"
  trap 'rm -rf "${SPM_LOCK_DIR}" 2>/dev/null || true' EXIT
}

release_spm_lock() {
  rm -rf "${SPM_LOCK_DIR}" 2>/dev/null || true
  trap - EXIT
}

needs_spm_resolve() {
  if [[ "${ACTION}" == "resolve" || "${ALLOW_PACKAGE_RESOLUTION}" -eq 1 ]]; then
    return 0
  fi
  if [[ ! -d "${SOURCE_PACKAGES_DIR}/checkouts" ]]; then
    return 0
  fi
  if [[ -n "${RESOLVED_SHA}" ]]; then
    if [[ ! -f "${SPM_STAMP_FILE}" ]] || [[ "$(cat "${SPM_STAMP_FILE}" 2>/dev/null || true)" != "${RESOLVED_SHA}" ]]; then
      return 0
    fi
  fi
  return 1
}

if needs_spm_resolve; then
  acquire_spm_lock
  if needs_spm_resolve; then
    resolve_cmd=(
      xcodebuild
      -resolvePackageDependencies
      -project "${PROJECT_PATH}"
      -scheme "${SCHEME}"
      -derivedDataPath "${DERIVED_DATA}"
      -clonedSourcePackagesDirPath "${SOURCE_PACKAGES_DIR}"
    )
    if [[ "${ALLOW_PACKAGE_RESOLUTION}" -eq 0 ]]; then
      resolve_cmd+=(-onlyUsePackageVersionsFromResolvedFile)
    fi
    if [[ "${QUIET}" -eq 1 ]]; then
      resolve_cmd+=(-quiet)
    fi
    "${resolve_cmd[@]}"
    if [[ -f "${PACKAGE_RESOLVED}" ]]; then
      RESOLVED_SHA="$(shasum -a 256 "${PACKAGE_RESOLVED}" | awk '{print $1}')"
      printf '%s\n' "${RESOLVED_SHA}" > "${SPM_STAMP_FILE}"
    fi
  fi
  release_spm_lock
fi

if [[ "${ACTION}" == "resolve" ]]; then
  exit 0
fi

cmd=(
  xcodebuild
  -project "${PROJECT_PATH}"
  -scheme "${SCHEME}"
  -configuration "${CONFIGURATION}"
  -destination "${DESTINATION}"
  -derivedDataPath "${DERIVED_DATA}"
  -clonedSourcePackagesDirPath "${SOURCE_PACKAGES_DIR}"
  -jobs "${JOBS}"
  -parallelizeTargets
)

if [[ "${ALLOW_PACKAGE_RESOLUTION}" -eq 0 ]]; then
  cmd+=(
    -onlyUsePackageVersionsFromResolvedFile
    -skipPackageUpdates
    -disableAutomaticPackageResolution
  )
fi

if [[ "${QUIET}" -eq 1 ]]; then
  cmd+=(-quiet)
fi

if [[ "${SHOW_TIMING}" -eq 1 ]]; then
  cmd+=(-showBuildTimingSummary)
fi

if [[ "${ACTION}" == "test" || "${ACTION}" == "test-without-building" ]]; then
  cmd+=(-enableCodeCoverage NO)
  if [[ "${PARALLEL_TESTING}" -eq 0 ]]; then
    cmd+=(
      -parallel-testing-enabled NO
      -maximum-concurrent-test-simulator-destinations 1
    )
  fi
  if [[ "${ALL_TESTS}" -eq 0 ]]; then
    if [[ "${#ONLY_TESTING[@]}" -gt 0 ]]; then
      for spec in "${ONLY_TESTING[@]}"; do
        cmd+=("-only-testing:${spec}")
      done
    else
      cmd+=("-only-testing:cardsTests")
    fi
  fi
fi

# Strip work CLI agents do not need in Debug builds
if [[ "${CONFIGURATION}" == "Debug" ]]; then
  cmd+=(
    COMPILER_INDEX_STORE_ENABLE=NO
    SWIFT_EMIT_LOC_STRINGS=NO
    ENABLE_PREVIEWS=NO
    ENABLE_CODE_COVERAGE=NO
    CLANG_COVERAGE_MAPPING=NO
  )
fi

if [[ "${DESTINATION}" == *"iOS Simulator"* ]]; then
  if [[ "${CONFIGURATION}" == "Debug" && "${ALL_ARCHS}" -eq 0 ]]; then
    cmd+=(
      "ARCHS=$(uname -m)"
      ONLY_ACTIVE_ARCH=YES
    )
  fi
else
  cmd+=(CODE_SIGNING_ALLOWED=NO)
fi

if [[ "${ENABLE_CACHE}" -eq 1 ]]; then
  cmd+=(
    COMPILATION_CACHE_ENABLE_CACHING=YES
    "COMPILATION_CACHE_CAS_PATH=${CAS_PATH}"
    "COMPILATION_CACHE_LIMIT_SIZE=${CAS_LIMIT_SIZE}"
    SWIFT_ENABLE_PREFIX_MAPPING=YES
    SWIFT_ENABLE_PROJECT_PREFIX_MAPPING=YES
    CLANG_ENABLE_PREFIX_MAPPING=YES
    CLANG_ENABLE_PROJECT_PREFIX_MAPPING=YES
  )
  if [[ "${CACHE_REMARKS}" -eq 1 ]]; then
    cmd+=(COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES)
  fi
else
  cmd+=(COMPILATION_CACHE_ENABLE_CACHING=NO)
fi

if [[ "${#EXTRA_ARGS[@]}" -gt 0 ]]; then
  cmd+=("${EXTRA_ARGS[@]}")
fi

cmd+=("${ACTION}")

run_with_build_queue() {
  if [[ "${USE_QUEUE}" -eq 0 ]]; then
    exec "${cmd[@]}"
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "[xcode-queue] Warning: python3 not found; running xcodebuild without queue." >&2
    exec "${cmd[@]}"
  fi

  mkdir -p "${QUEUE_DIR}"
  exec python3 - "${QUEUE_DIR}" "${QUEUE_MAX_CONCURRENT}" "${QUEUE_TIMEOUT}" "Holder:${SCHEME}:${ACTION}" "${cmd[@]}" <<'PY'
import fcntl
import json
import os
import signal
import subprocess
import sys
import time

queue_dir = sys.argv[1]
max_concurrent = int(sys.argv[2])
timeout_sec = int(sys.argv[3])
label = sys.argv[4]
cmd = sys.argv[5:]

waiters_dir = os.path.join(queue_dir, "waiters")
os.makedirs(waiters_dir, exist_ok=True)
queue_lock_path = os.path.join(queue_dir, "queue.lock")

ticket_path = None
ticket_fd = None
slot_fd = None
slot_meta_path = None
proc = None
stop_sig = None


def lock_queue():
    fd = os.open(queue_lock_path, os.O_CREAT | os.O_RDWR, 0o666)
    fcntl.flock(fd, fcntl.LOCK_EX)
    return fd


def unlock_queue(fd):
    try:
        fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


def cleanup_ticket():
    global ticket_path, ticket_fd
    if ticket_path is None:
        return
    try:
        qfd = lock_queue()
        try:
            try:
                os.unlink(ticket_path)
            except FileNotFoundError:
                pass
        finally:
            unlock_queue(qfd)
    except OSError:
        pass
    if ticket_fd is not None:
        try:
            os.close(ticket_fd)
        except OSError:
            pass
    ticket_path = None
    ticket_fd = None


def cleanup_slot():
    global slot_fd, slot_meta_path
    if slot_meta_path is not None:
        try:
            os.unlink(slot_meta_path)
        except FileNotFoundError:
            pass
        slot_meta_path = None
    if slot_fd is not None:
        try:
            fcntl.flock(slot_fd, fcntl.LOCK_UN)
            os.close(slot_fd)
        except OSError:
            pass
        slot_fd = None


def prune_and_list_waiters(my_name):
    live = []
    try:
        names = sorted(n for n in os.listdir(waiters_dir) if n.endswith(".wait"))
    except FileNotFoundError:
        return live
    for name in names:
        if name == my_name:
            live.append(name)
            continue
        path = os.path.join(waiters_dir, name)
        try:
            fd = os.open(path, os.O_RDWR)
        except FileNotFoundError:
            continue
        except OSError:
            continue
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(fd)
            live.append(name)
        else:
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass
            try:
                fcntl.flock(fd, fcntl.LOCK_UN)
            finally:
                os.close(fd)
    return live


def try_claim_slot():
    for idx in range(1, max_concurrent + 1):
        path = os.path.join(queue_dir, f"slot-{idx}.lock")
        fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o666)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return idx, fd
        except BlockingIOError:
            os.close(fd)
    return None, None


def active_holders():
    holders = []
    now_ts = int(time.time())
    for idx in range(1, max_concurrent + 1):
        lock_path = os.path.join(queue_dir, f"slot-{idx}.lock")
        if not os.path.exists(lock_path):
            continue
        try:
            fd = os.open(lock_path, os.O_RDWR)
        except OSError:
            continue
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(fd)
            meta_path = os.path.join(queue_dir, f"slot-{idx}.meta")
            desc = f"slot {idx}"
            try:
                with open(meta_path, "r", encoding="utf-8") as mf:
                    meta = json.load(mf)
                age = max(0, now_ts - int(meta.get("started_at", now_ts)))
                desc = f"slot {idx}: {meta.get('label', 'xcodebuild')} pid {meta.get('pid', '?')}, {age}s"
            except Exception:
                pass
            holders.append(desc)
        else:
            try:
                fcntl.flock(fd, fcntl.LOCK_UN)
            finally:
                os.close(fd)
    return holders


def handle_signal(signum, _frame):
    global stop_sig
    stop_sig = signum
    if proc is not None and proc.poll() is None:
        try:
            proc.send_signal(signum)
        except OSError:
            pass


signal.signal(signal.SIGINT, handle_signal)
signal.signal(signal.SIGTERM, handle_signal)
signal.signal(signal.SIGHUP, handle_signal)

start_wait = time.monotonic()
last_log = 0.0
waited = False
slot_idx = None

try:
    while True:
        if stop_sig is not None:
            cleanup_ticket()
            sys.exit(128 + stop_sig)

        qfd = lock_queue()
        try:
            my_name = os.path.basename(ticket_path) if ticket_path else None
            live = prune_and_list_waiters(my_name)
            can_claim = (not live) if my_name is None else (live[0] == my_name)
            if can_claim:
                slot_idx, slot_fd = try_claim_slot()
                if slot_fd is not None:
                    slot_meta_path = os.path.join(queue_dir, f"slot-{slot_idx}.meta")
                    meta = {
                        "pid": os.getpid(),
                        "label": label,
                        "started_at": int(time.time()),
                    }
                    tmp_meta = f"{slot_meta_path}.{os.getpid()}.tmp"
                    with open(tmp_meta, "w", encoding="utf-8") as mf:
                        json.dump(meta, mf)
                    os.replace(tmp_meta, slot_meta_path)
                    if ticket_path is not None:
                        try:
                            os.unlink(ticket_path)
                        except FileNotFoundError:
                            pass
                        os.close(ticket_fd)
                        ticket_path = None
                        ticket_fd = None
                    break

            if ticket_path is None:
                waited = True
                ticket_name = f"{time.time_ns():020d}-{os.getpid():08d}.wait"
                ticket_path = os.path.join(waiters_dir, ticket_name)
                ticket_fd = os.open(ticket_path, os.O_CREAT | os.O_RDWR, 0o666)
                fcntl.flock(ticket_fd, fcntl.LOCK_EX)
                os.write(ticket_fd, f"{os.getpid()} {label}\n".encode("utf-8"))
                live.append(ticket_name)
                live.sort()
                my_name = ticket_name

            pos = live.index(my_name) + 1
            holders = active_holders()
        finally:
            unlock_queue(qfd)

        elapsed = time.monotonic() - start_wait
        if timeout_sec > 0 and elapsed >= timeout_sec:
            cleanup_ticket()
            detail = "; ".join(holders) if holders else "active build"
            sys.stderr.write(
                f"[xcode-queue] Timed out after {int(elapsed)}s waiting for build slot ({detail}).\n"
            )
            sys.exit(124)

        now = time.monotonic()
        if last_log == 0.0 or (now - last_log) >= 15.0:
            detail = "; ".join(holders) if holders else "active build"
            sys.stderr.write(
                f"[xcode-queue] Waiting for build slot (position {pos}, waited {int(elapsed)}s; {detail})...\n"
            )
            sys.stderr.flush()
            last_log = now

        time.sleep(0.5)

    if waited:
        sys.stderr.write(
            f"[xcode-queue] Acquired slot {slot_idx} after {int(time.monotonic() - start_wait)}s ({label}).\n"
        )
        sys.stderr.flush()

    proc = subprocess.Popen(cmd, close_fds=True)
    rc = proc.wait()
    if rc < 0:
        sys.exit(128 + (-rc))
    sys.exit(rc)
finally:
    cleanup_ticket()
    cleanup_slot()
PY
}

run_with_build_queue
