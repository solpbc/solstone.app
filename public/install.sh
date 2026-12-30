#!/bin/sh
{
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc


INSTALLER_REVISION=42
EMBEDDED_MIN_INSTALLER_REVISION=20
TEST_SEAM=0

PLATFORM_KEY_ID="2938B1EBDC1E3876"
PLATFORM_PUBKEY="RWR2OB7c67E4KfRo4OnyOoXnvfOl+sum7TG6LscqXmN8mv/Q55nlBzCD"

JOURNAL_KEY_ID="B44073BF49E0D944"
JOURNAL_PUBKEY="RWRE2eBJv3NAtN0mF5+kqygYyP/ocYNw1Ng9yJhAKgyTflNV9NabMMjq"

DESKTOP_KEY_ID="19EC9FAF7B331CF2"
DESKTOP_PUBKEY="RWTyHDN7r5/sGTjcpaSzR+tGcH324jnxrsd7dRnfK7Qn/FAbAzU1JyGe"

TMUX_KEY_ID="365708FAD9F80092"
TMUX_PUBKEY="RWSSAPjZ+ghXNvb4ExBLSd59dQMtjqW+xIZcl9MWfpWvjsTws6sBPEZz"

DEFAULT_ORIGIN="https://updates.solstone.app"

init_bundled_runtime() {
    BUNDLED_RUNTIME="${SCRATCH_DIR}/runtime"
    mkdir -p "$BUNDLED_RUNTIME/helpers" || report_exit refusal runtime-unavailable "$(solstone_msg 100)"
    if ! cat > "$BUNDLED_RUNTIME/helpers/solstone-pkg-helper.sh" <<'SOLSTONE_RUNTIME_FILE_0_END'
#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc

# Closed-vocabulary privileged package helper for Solstone platform installer.
# Invoked via sudo -n by the non-root installer when package-route mutation is required.
# Never accepts a caller-selected verifier executable path; never allows test flags under uid 0.

set -efu
umask 077

# Replaced with ALLOW_TEST_FLAGS=0 in production embedded builds.
ALLOW_TEST_FLAGS=0

HELPER_UID=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
if [ "$HELPER_UID" -eq 0 ]; then
    PATH="/usr/sbin:/usr/bin:/sbin:/bin"
    export PATH
fi

# Upper bound for package copy arithmetic (16 GiB) to avoid 64-bit overflow.
MAX_PACKAGE_BYTES=17179869184

# Default production paths (immutable under uid 0 or ALLOW_TEST_FLAGS=0).
LOCK_DIR="/run/lock/solstone-platform"
ETC_ROOT="/etc"
STAGE_DIR="/var/cache/solstone/pkg-stage"
FAKE_PKG_DB=""
FAKE_ROOT=""
FAKE_JOURNAL_LAUNCHER=""

forbid_test_flag() {
    echo "ERROR:test-flags-forbidden"
    exit 1
}

require_flag_value() {
    if [ "$1" -lt 2 ]; then
        echo "ERROR:unknown-flag:$2" >&2
        exit 1
    fi
}

while [ $# -gt 0 ]; do
    case "$1" in
        --lock-dir)
            if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ]; then forbid_test_flag; fi
            require_flag_value "$#" "$1"
            LOCK_DIR="$2"
            shift 2
            ;;
        --etc-root)
            if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ]; then forbid_test_flag; fi
            require_flag_value "$#" "$1"
            ETC_ROOT="$2"
            shift 2
            ;;
        --stage-dir)
            if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ]; then forbid_test_flag; fi
            require_flag_value "$#" "$1"
            STAGE_DIR="$2"
            shift 2
            ;;
        --fake-pkg-db)
            if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ]; then forbid_test_flag; fi
            require_flag_value "$#" "$1"
            FAKE_PKG_DB="$2"
            shift 2
            ;;
        --fake-root)
            if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ]; then forbid_test_flag; fi
            require_flag_value "$#" "$1"
            FAKE_ROOT="$2"
            shift 2
            ;;
        --fake-journal-launcher)
            if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ]; then forbid_test_flag; fi
            require_flag_value "$#" "$1"
            FAKE_JOURNAL_LAUNCHER="$2"
            shift 2
            ;;
        *)
            echo "ERROR:unknown-flag:$1" >&2
            exit 1
            ;;
    esac
done

RECEIPT_FILE="${ETC_ROOT}/solstone/install.conf"
ACTIVE_APPLY_SLOT=""

remove_slot_files() {
    rsf_slot="$1"
    case "$rsf_slot" in
        pkg.[A-Za-z0-9._-]*) ;;
        *) return 0 ;;
    esac
    case "$rsf_slot" in
        */*|*..*) return 0 ;;
    esac
    rsf_dir="${STAGE_DIR}/${rsf_slot}"
    rsf_plan="${STAGE_DIR}/.meta/${rsf_slot}.plan"
    if [ -L "$rsf_dir" ]; then
        rm -f "$rsf_dir" 2>/dev/null || true
    elif [ -e "$rsf_dir" ]; then
        rm -rf "$rsf_dir" 2>/dev/null || true
    fi
    rm -f "$rsf_plan" 2>/dev/null || true
}

cleanup_apply_slot() {
    if [ -n "${ACTIVE_APPLY_SLOT:-}" ]; then
        cas_slot="$ACTIVE_APPLY_SLOT"
        ACTIVE_APPLY_SLOT=""
        remove_slot_files "$cas_slot"
    fi
}

trap cleanup_apply_slot EXIT

# Sanitization helpers: reject metacharacters, escapes, traversal.
validate_name() {
    name="$1"
    case "$name" in
        *[!A-Za-z0-9._-]*)
            echo "ERROR:invalid-package-name" >&2
            exit 1
            ;;
        "")
            echo "ERROR:empty-package-name" >&2
            exit 1
            ;;
    esac
}

validate_path() {
    target_path="$1"
    case "$target_path" in
        /*) ;;
        *)
            echo "ERROR:path-not-absolute" >&2
            exit 1
            ;;
    esac
    case "$target_path" in
        *..*|*\;*|*\&*|*\|*|*\`*|*\$*|*\(*|*\)*|*\<*|*\>*|*\\*)
            echo "ERROR:path-unsafe" >&2
            exit 1
            ;;
    esac
}

is_valid_sha256() {
    [ "${#1}" -eq 64 ] || return 1
    case "$1" in
        *[!0123456789abcdef]*) return 1 ;;
    esac
    return 0
}

is_valid_pkg_bytes() {
    case "$1" in
        ''|0|0*|*[!0123456789]*) return 1 ;;
    esac
    [ "${#1}" -le 11 ] || return 1
    [ "$1" -le "$MAX_PACKAGE_BYTES" ] || return 1
    return 0
}

is_valid_pid() {
    case "$1" in
        ''|0|0*|*[!0123456789]*) return 1 ;;
    esac
    [ "${#1}" -le 10 ] || return 1
    return 0
}

is_valid_pkg_basename() {
    ivb_type="$1"
    ivb_base="$2"
    case "$ivb_base" in
        ''|.*|*[!A-Za-z0-9._-]*) return 1 ;;
    esac
    case "${ivb_type}:${ivb_base}" in
        deb:*.deb|rpm:*.rpm) return 0 ;;
        *) return 1 ;;
    esac
}

current_boot_id() {
    if [ -r /proc/sys/kernel/random/boot_id ]; then
        awk 'NR == 1 { gsub(/[[:space:]]+/, "", $0); if ($0 != "") print $0 }' /proc/sys/kernel/random/boot_id 2>/dev/null || true
    fi
}

# Read a field from /proc/<pid>/stat after the final ')'.
# Remainder field $1 is state (kernel #3), $2 is ppid (#4), $20 is starttime (#22).
proc_stat_after_comm() {
    psac_pid="$1"
    psac_field="$2"
    [ -r "/proc/${psac_pid}/stat" ] || return 1
    awk -v idx="$psac_field" '
        {
            raw = raw (NR > 1 ? "\n" : "") $0
        }
        END {
            last = 0
            for (i = length(raw); i >= 1; i--) {
                if (substr(raw, i, 1) == ")") {
                    last = i
                    break
                }
            }
            if (last == 0) exit 1
            rest = substr(raw, last + 1)
            sub(/^[[:space:]]+/, "", rest)
            n = split(rest, f, /[[:space:]]+/)
            if (idx < 1 || idx > n || f[idx] == "") exit 1
            print f[idx]
        }
    ' "/proc/${psac_pid}/stat" 2>/dev/null
}

caller_pid_is_ancestor() {
    cpia_wanted="$1"
    is_valid_pid "$cpia_wanted" || return 1
    cpia_cur="$$"
    cpia_hops=0
    while [ "$cpia_hops" -lt 64 ]; do
        if [ "$cpia_cur" = "$cpia_wanted" ]; then
            return 0
        fi
        [ "$cpia_cur" -gt 1 ] || return 1
        cpia_next=$(proc_stat_after_comm "$cpia_cur" 2) || return 1
        is_valid_pid "$cpia_next" || return 1
        [ "$cpia_next" != "$cpia_cur" ] || return 1
        cpia_cur="$cpia_next"
        cpia_hops=$((cpia_hops + 1))
    done
    return 1
}

acquire_lock() {
    if [ -L "$LOCK_DIR" ]; then
        echo "ERROR:lock-dir-symlink"
        exit 1
    fi
    mkdir -p "$LOCK_DIR"
    chmod 0755 "$LOCK_DIR" 2>/dev/null || true
    LOCK_FILE="${LOCK_DIR}/lock"
    if [ -L "$LOCK_FILE" ]; then
        echo "ERROR:lock-file-symlink"
        exit 1
    fi
    exec 9>>"$LOCK_FILE"
    if command -v flock >/dev/null 2>&1; then
        if ! flock -n 9; then
            echo "ERROR:package-locked"
            exit 1
        fi
    fi
}

check_dir_owner_and_mode() {
    cdom_path="$1"
    cdom_expected_uid="$2"
    cdom_require_exec="$3"
    [ ! -L "$cdom_path" ] && [ -d "$cdom_path" ] || return 1
    cdom_info=$(stat -c '%u %a' "$cdom_path" 2>/dev/null) || return 1
    # shellcheck disable=SC2086
    set -- $cdom_info
    [ $# -eq 2 ] || return 1
    [ "$1" = "$cdom_expected_uid" ] || return 1
    case "$2" in ''|*[!0-7]*) return 1 ;; esac
    cdom_oct="0${2}"
    [ $(( cdom_oct & 0022 )) -eq 0 ] || return 1
    if [ "$cdom_require_exec" -eq 1 ]; then
        [ $(( cdom_oct & 0001 )) -ne 0 ] || return 1
    fi
    return 0
}

ensure_stage_dir() {
    if [ "$HELPER_UID" -eq 0 ]; then
        for esd_parent in /var /var/cache; do
            if ! check_dir_owner_and_mode "$esd_parent" 0 1; then
                echo "ERROR:stage-dir-invalid"
                return 1
            fi
        done
        for esd_leaf in /var/cache/solstone /var/cache/solstone/pkg-stage; do
            if [ -L "$esd_leaf" ]; then
                echo "ERROR:stage-dir-invalid"
                return 1
            fi
            if [ ! -e "$esd_leaf" ]; then
                if ! mkdir "$esd_leaf" || ! chmod 0711 "$esd_leaf"; then
                    echo "ERROR:stage-dir-invalid"
                    return 1
                fi
            elif ! check_dir_owner_and_mode "$esd_leaf" 0 0 || ! chmod 0711 "$esd_leaf"; then
                echo "ERROR:stage-dir-invalid"
                return 1
            fi
        done
    else
        validate_path "$STAGE_DIR"
        if [ -L "$STAGE_DIR" ]; then
            echo "ERROR:stage-dir-invalid"
            return 1
        fi
        if ! mkdir -p "$STAGE_DIR" || ! chmod 0700 "$STAGE_DIR"; then
            echo "ERROR:stage-dir-invalid"
            return 1
        fi
        if ! check_dir_owner_and_mode "$STAGE_DIR" "$HELPER_UID" 0; then
            echo "ERROR:stage-dir-invalid"
            return 1
        fi
    fi
    META_DIR="${STAGE_DIR}/.meta"
    if [ -L "$META_DIR" ]; then
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    if [ ! -e "$META_DIR" ]; then
        if ! mkdir "$META_DIR"; then
            echo "ERROR:stage-dir-invalid"
            return 1
        fi
    fi
    if ! check_dir_owner_and_mode "$META_DIR" "$HELPER_UID" 0 || ! chmod 0700 "$META_DIR"; then
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    return 0
}

parse_staged_slot_path() {
    pssp_path="$1"
    validate_path "$pssp_path"
    case "$pssp_path" in
        "${STAGE_DIR}/"*) ;;
        *) return 1 ;;
    esac
    pssp_rel="${pssp_path#"${STAGE_DIR}/"}"
    pssp_slot="${pssp_rel%%/*}"
    pssp_fname="${pssp_rel#*/}"
    [ "$pssp_slot" != "$pssp_rel" ] || return 1
    case "$pssp_fname" in
        */*|''|.*|*[!A-Za-z0-9._-]*) return 1 ;;
    esac
    case "$pssp_slot" in
        pkg.[A-Za-z0-9._-]*) ;;
        *) return 1 ;;
    esac
    case "$pssp_slot" in
        *..*) return 1 ;;
    esac
    PARSED_SLOT="$pssp_slot"
    PARSED_SLOT_DIR="${STAGE_DIR}/${pssp_slot}"
    PARSED_PLAN="${STAGE_DIR}/.meta/${pssp_slot}.plan"
    PARSED_FNAME="$pssp_fname"
    return 0
}

plan_file_get() {
    pfg_file="$1"
    pfg_key="$2"
    awk -F '=' -v k="$pfg_key" '
        $1 == k {
            val = substr($0, length(k) + 2)
            print val
            found = 1
            exit 0
        }
        END { if (!found) exit 1 }
    ' "$pfg_file" 2>/dev/null
}

read_plan_record() {
    rpr_file="$1"
    [ ! -L "$rpr_file" ] && [ -f "$rpr_file" ] || return 1
    rpr_stat=$(stat -c '%u %h %a' "$rpr_file" 2>/dev/null) || return 1
    # shellcheck disable=SC2086
    set -- $rpr_stat
    [ $# -eq 3 ] && [ "$1" = "$HELPER_UID" ] && [ "$2" -eq 1 ] && [ "$3" = "600" ] || return 1
    PLAN_TYPE=$(plan_file_get "$rpr_file" type) || return 1
    PLAN_MANAGER=$(plan_file_get "$rpr_file" manager) || return 1
    PLAN_ACTION=$(plan_file_get "$rpr_file" action) || return 1
    PLAN_EXTRA=$(plan_file_get "$rpr_file" extra) || return 1
    PLAN_STAGED_PATH=$(plan_file_get "$rpr_file" staged_path) || return 1
    PLAN_SHA256=$(plan_file_get "$rpr_file" sha256) || return 1
    PLAN_BYTES=$(plan_file_get "$rpr_file" bytes) || return 1
    PLAN_PKG_NAME=$(plan_file_get "$rpr_file" pkg_name) || return 1
    PLAN_PKG_VERSION=$(plan_file_get "$rpr_file" pkg_version) || return 1
    PLAN_PKG_ARCH=$(plan_file_get "$rpr_file" pkg_arch) || return 1
    PLAN_DEV=$(plan_file_get "$rpr_file" dev) || return 1
    PLAN_INODE=$(plan_file_get "$rpr_file" inode) || return 1
    PLAN_BOOT_ID=$(plan_file_get "$rpr_file" boot_id) || return 1
    PLAN_OWNER_PID=$(plan_file_get "$rpr_file" owner_pid) || return 1
    PLAN_OWNER_START=$(plan_file_get "$rpr_file" owner_starttime) || return 1
    is_valid_sha256 "$PLAN_SHA256" || return 1
    is_valid_pkg_bytes "$PLAN_BYTES" || return 1
    is_valid_pid "$PLAN_OWNER_PID" || return 1
    case "$PLAN_OWNER_START" in ''|*[!0-9]*) return 1 ;; esac
    case "$PLAN_DEV:$PLAN_INODE" in *[!0-9:]*) return 1 ;; esac
    [ -n "$PLAN_DEV" ] && [ -n "$PLAN_INODE" ] && [ -n "$PLAN_BOOT_ID" ] || return 1
    return 0
}

slot_owner_is_live() {
    soil_plan="$1"
    read_plan_record "$soil_plan" || return 1
    soil_boot=$(current_boot_id)
    [ -n "$soil_boot" ] && [ "$PLAN_BOOT_ID" = "$soil_boot" ] || return 1
    soil_state=$(proc_stat_after_comm "$PLAN_OWNER_PID" 1) || return 1
    [ "$soil_state" != "Z" ] || return 1
    soil_start=$(proc_stat_after_comm "$PLAN_OWNER_PID" 20) || return 1
    [ "$soil_start" = "$PLAN_OWNER_START" ] || return 1
    return 0
}

sweep_stage_slots() {
    sss_caller_pid="$1"
    LIVE_FOREIGN_SLOT=0
    if ! caller_pid_is_ancestor "$sss_caller_pid"; then
        echo "ERROR:package-locked"
        return 1
    fi
    sss_caller_start=$(proc_stat_after_comm "$sss_caller_pid" 20) || {
        echo "ERROR:stage-owner-invalid"
        return 1
    }
    case "$sss_caller_start" in
        ''|*[!0-9]*)
            echo "ERROR:stage-owner-invalid"
            return 1
            ;;
    esac
    ensure_stage_dir || return 1

    set +f
    for sss_entry in "${STAGE_DIR}"/pkg.*; do
        if [ ! -e "$sss_entry" ] && [ ! -L "$sss_entry" ]; then
            continue
        fi
        sss_slot="${sss_entry##*/}"
        if [ -L "$sss_entry" ]; then
            set -f
            remove_slot_files "$sss_slot"
            set +f
            continue
        fi
        sss_plan="${STAGE_DIR}/.meta/${sss_slot}.plan"
        set -f
        if slot_owner_is_live "$sss_plan"; then
            if [ "$PLAN_OWNER_PID" = "$sss_caller_pid" ] && [ "$PLAN_OWNER_START" = "$sss_caller_start" ]; then
                remove_slot_files "$sss_slot"
            else
                LIVE_FOREIGN_SLOT=1
            fi
        else
            remove_slot_files "$sss_slot"
        fi
        set +f
    done
    for sss_plan in "${STAGE_DIR}/.meta"/pkg.*.plan; do
        if [ ! -e "$sss_plan" ] && [ ! -L "$sss_plan" ]; then
            continue
        fi
        sss_base="${sss_plan##*/}"
        sss_slot="${sss_base%.plan}"
        if [ -L "$sss_plan" ] || [ ! -d "${STAGE_DIR}/${sss_slot}" ]; then
            rm -f "$sss_plan" 2>/dev/null || true
            continue
        fi
        set -f
        if ! slot_owner_is_live "$sss_plan"; then
            remove_slot_files "$sss_slot"
        fi
        set +f
    done
    set -f
    return 0
}

handle_sweep_pkg_stage() {
    sweep_stage_slots "$1" || return 1
    echo "OK"
}

handle_clean_pkg_stage() {
    hcps_path="$1"
    hcps_caller_pid="$2"
    if ! caller_pid_is_ancestor "$hcps_caller_pid"; then
        echo "ERROR:package-locked"
        return 1
    fi
    hcps_caller_start=$(proc_stat_after_comm "$hcps_caller_pid" 20) || {
        echo "ERROR:stage-owner-invalid"
        return 1
    }
    ensure_stage_dir || return 1
    if ! parse_staged_slot_path "$hcps_path"; then
        echo "ERROR:stale-plan"
        return 1
    fi
    if slot_owner_is_live "$PARSED_PLAN"; then
        if [ "$PLAN_OWNER_PID" != "$hcps_caller_pid" ] || [ "$PLAN_OWNER_START" != "$hcps_caller_start" ]; then
            echo "ERROR:package-locked"
            return 1
        fi
    fi
    remove_slot_files "$PARSED_SLOT"
    echo "OK"
}

handle_query_pkg() {
    pkg_type="$1"
    pkg_name="$2"
    validate_name "$pkg_name"

    if [ "$ALLOW_TEST_FLAGS" -eq 1 ] && [ "$HELPER_UID" -ne 0 ] && [ -n "$FAKE_PKG_DB" ] && [ -d "$FAKE_PKG_DB" ]; then
        db_file="${FAKE_PKG_DB}/${pkg_type}/${pkg_name}"
        if [ -f "$db_file" ]; then
            if ! awk '
                NR == 1 && NF == 4 && ($1 == "INSTALLED" || $1 == "UNCONFIGURED") && $2 ~ /^[A-Za-z0-9._-]+$/ && $3 ~ /^[^[:space:]]+$/ && $4 ~ /^[A-Za-z0-9._-]+$/ { valid = 1; next }
                { invalid = 1 }
                END { exit !(valid && !invalid) }
            ' "$db_file"; then
                echo "ERROR:query-malformed"
                return 1
            fi
            cat "$db_file"
            return 0
        fi
        echo "ABSENT"
        return 0
    fi

    if [ "$pkg_type" = "deb" ]; then
        if ! command -v dpkg-query >/dev/null 2>&1; then
            echo "ERROR:query-unavailable"
            return 1
        fi
        if query_raw=$(dpkg-query -W -f='${Status}\t${Package}\t${Version}\t${Architecture}\n' "$pkg_name" 2>/dev/null); then
            :
        else
            query_status=$?
            if [ "$query_status" -eq 1 ]; then
                echo "ABSENT"
                return 0
            fi
            echo "ERROR:query-failed"
            return 1
        fi
        if ! query_out=$(printf '%s\n' "$query_raw" | awk -F '\t' -v wanted="$pkg_name" '
            NR != 1 || NF != 4 { bad = 1; next }
            $2 != wanted || $3 == "" || $4 !~ /^[A-Za-z0-9._-]+$/ { bad = 1; next }
            $1 == "install ok installed" { print "INSTALLED " $2 " " $3 " " $4; seen = 1; next }
            $1 == "install ok unpacked" || $1 == "install ok half-configured" || $1 == "install ok triggers-awaited" || $1 == "install ok triggers-pending" { print "UNCONFIGURED " $2 " " $3 " " $4; seen = 1; next }
            $1 == "deinstall ok config-files" { print "CONFIG_FILES " $2 " " $3 " " $4; seen = 1; next }
            { bad = 1 }
            END { exit !(seen && !bad) }
        '); then
            echo "ERROR:query-malformed"
            return 1
        fi
        printf '%s\n' "$query_out"
    elif [ "$pkg_type" = "rpm" ]; then
        if ! command -v rpm >/dev/null 2>&1; then
            echo "ERROR:query-unavailable"
            return 1
        fi
        if query_raw=$(rpm -q --queryformat '%{NAME}\t%{VERSION}-%{RELEASE}\t%{ARCH}\n' "$pkg_name" 2>/dev/null); then
            :
        else
            query_status=$?
            if [ "$query_status" -eq 1 ]; then
                echo "ABSENT"
                return 0
            fi
            echo "ERROR:query-failed"
            return 1
        fi
        if ! query_out=$(printf '%s\n' "$query_raw" | awk -F '\t' -v wanted="$pkg_name" '
            NR != 1 || NF != 3 { bad = 1; next }
            $1 != wanted || $2 == "" || $3 !~ /^[A-Za-z0-9._-]+$/ { bad = 1; next }
            { print "INSTALLED " $1 " " $2 " " $3; seen = 1 }
            END { exit !(seen && !bad) }
        '); then
            echo "ERROR:query-malformed"
            return 1
        fi
        printf '%s\n' "$query_out"
    else
        echo "ERROR:unsupported-pkg-type"
        return 1
    fi
}

parse_archive_identity() {
    # Package placeholders belong to dpkg-deb, not the shell.
    # shellcheck disable=SC2016
    case "$1" in
        deb) dpkg-deb --show --showformat='${Package} ${Version} ${Architecture}\n' "$2" ;;
        rpm) rpm -qp --queryformat '%{NAME} %{VERSION}-%{RELEASE} %{ARCH}\n' "$2" ;;
        *) return 1 ;;
    esac
}

resolve_manager_name() {
    case "$1" in
        deb) printf 'apt-get\n' ;;
        rpm)
            if command -v zypper >/dev/null 2>&1 && ! command -v dnf >/dev/null 2>&1; then
                printf 'zypper\n'
            else
                printf 'dnf\n'
            fi
            ;;
        *) return 1 ;;
    esac
}

resolve_rpm_action() {
    pkg_name="$1"
    target_identity="$2"
    if ! existing_identity=$(handle_query_pkg rpm "$pkg_name"); then
        if [ -n "$existing_identity" ]; then
            printf '%s\n' "$existing_identity"
        else
            echo "ERROR:query-failed"
        fi
        return 1
    fi
    if [ "$existing_identity" = "$target_identity" ]; then
        RESOLVED_ACTION="reinstall"
    else
        RESOLVED_ACTION="install"
    fi
    return 0
}

# A new system has no package index yet, and apt then leaves out recommended
# packages without saying so. An old index still helps when a source doesn't
# answer, so neither a failure nor a long wait is a reason to stop.
refresh_package_index() {
    [ "$1" = deb ] || return 0
    timeout 180 apt-get update >&2 || echo "solstone-pkg-helper: apt-get update did not finish" >&2
}

package_manager_command() {
    pmc_mode="$1"
    pmc_type="$2"
    pmc_action="$3"
    pmc_path="$4"
    pmc_extra="${5:-}"
    case "$pmc_type" in
        deb)
            if [ "$pmc_action" != "reinstall" ]; then
                echo "ERROR:plan-invalid"
                return 1
            fi
            if [ "$pmc_extra" = "no-weak-deps" ]; then
                set -- apt-get install -y --reinstall --no-remove --no-install-recommends "$pmc_path"
            else
                set -- apt-get install -y --reinstall --no-remove "$pmc_path"
            fi
            if [ "$pmc_mode" = "plan" ]; then
                # The refresh runs before the last check of the package.
                printf 'apt-get update; DEBIAN_FRONTEND=noninteractive'
                for arg in "$@"; do
                    printf ' %s' "$arg"
                done
                printf '\n'
                return 0
            elif [ "$pmc_mode" = "exec" ]; then
                DEBIAN_FRONTEND=noninteractive "$@" >&2
                return $?
            fi
            ;;
        rpm)
            case "$pmc_action" in
                install|reinstall) ;;
                *)
                    echo "ERROR:plan-invalid"
                    return 1
                    ;;
            esac
            if command -v zypper >/dev/null 2>&1 && ! command -v dnf >/dev/null 2>&1; then
                # Only the individually verified local RPM is unsigned.
                # Dependencies still use the repository's signature policy.
                set -- zypper --non-interactive install --allow-unsigned-rpm
                if [ "$pmc_extra" = no-weak-deps ]; then set -- "$@" --no-recommends; else set -- "$@" --recommends; fi
                [ "$pmc_action" != reinstall ] || set -- "$@" --force
                set -- "$@" "$pmc_path"
            elif [ "$pmc_extra" = "no-weak-deps" ]; then
                set -- dnf -y --setopt=localpkg_gpgcheck=False --setopt=install_weak_deps=False "$pmc_action" "$pmc_path"
            else
                set -- dnf -y --setopt=localpkg_gpgcheck=False "$pmc_action" "$pmc_path"
            fi
            if [ "$pmc_mode" = "plan" ]; then
                first=1
                for arg in "$@"; do
                    if [ $first -eq 1 ]; then
                        printf '%s' "$arg"
                        first=0
                    else
                        printf ' %s' "$arg"
                    fi
                done
                printf '\n'
                return 0
            elif [ "$pmc_mode" = "exec" ]; then
                "$@" >&2
                return $?
            fi
            ;;
        *)
            echo "ERROR:plan-invalid"
            return 1
            ;;
    esac
}

stage_package_slot() {
    sps_type="$1"
    sps_src="$2"
    sps_sha="$3"
    sps_bytes="$4"
    sps_caller_pid="$5"
    sps_extra="${6:-}"
    case "$sps_type" in
        deb|rpm) ;;
        *)
            echo "ERROR:unsupported-pkg-type"
            return 1
            ;;
    esac
    validate_path "$sps_src"
    if ! is_valid_sha256 "$sps_sha" || ! is_valid_pkg_bytes "$sps_bytes"; then
        echo "ERROR:plan-invalid"
        return 1
    fi
    sps_base="${sps_src##*/}"
    if ! is_valid_pkg_basename "$sps_type" "$sps_base"; then
        echo "ERROR:archive-missing ${sps_base}"
        return 1
    fi
    if [ -L "$sps_src" ] || [ -p "$sps_src" ] || [ ! -f "$sps_src" ]; then
        echo "ERROR:archive-missing ${sps_base}"
        return 1
    fi
    sps_boot=$(current_boot_id)
    if [ -z "$sps_boot" ]; then
        echo "ERROR:stage-owner-invalid"
        return 1
    fi
    sweep_stage_slots "$sps_caller_pid" || return 1
    if [ "$LIVE_FOREIGN_SLOT" -eq 1 ]; then
        echo "ERROR:package-locked"
        return 1
    fi
    sps_owner_start=$(proc_stat_after_comm "$sps_caller_pid" 20) || {
        echo "ERROR:stage-owner-invalid"
        return 1
    }
    case "$sps_owner_start" in
        ''|*[!0-9]*)
            echo "ERROR:stage-owner-invalid"
            return 1
            ;;
    esac

    if ! sps_slot_dir=$(mktemp -d "${STAGE_DIR}/pkg.XXXXXXXXXX" 2>/dev/null); then
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    sps_slot="${sps_slot_dir##*/}"
    if ! chmod 0700 "$sps_slot_dir"; then
        remove_slot_files "$sps_slot"
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    sps_staged="${sps_slot_dir}/${sps_base}"
    sps_blocks=$(( (sps_bytes + 1048576) / 1048576 ))
    if ! dd if="$sps_src" of="$sps_staged" bs=1048576 count="$sps_blocks" iflag=nonblock,nofollow,fullblock status=none 2>/dev/null; then
        remove_slot_files "$sps_slot"
        echo "ERROR:archive-missing ${sps_base}"
        return 1
    fi
    if ! chmod 0600 "$sps_staged"; then
        remove_slot_files "$sps_slot"
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    if [ -L "$sps_staged" ] || [ ! -f "$sps_staged" ]; then
        remove_slot_files "$sps_slot"
        echo "ERROR:archive-missing ${sps_base}"
        return 1
    fi
    if ! sps_stat=$(stat -c '%u %h %a %d %i %s' "$sps_staged" 2>/dev/null); then
        remove_slot_files "$sps_slot"
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    # shellcheck disable=SC2086
    set -- $sps_stat
    if [ $# -ne 6 ] || [ "$1" != "$HELPER_UID" ] || [ "$2" -ne 1 ] || [ "$3" != "600" ]; then
        remove_slot_files "$sps_slot"
        echo "ERROR:stage-dir-invalid"
        return 1
    fi
    sps_dev="$4"
    sps_inode="$5"
    sps_actual_bytes="$6"
    if [ "$sps_actual_bytes" != "$sps_bytes" ]; then
        remove_slot_files "$sps_slot"
        echo "ERROR:digest-mismatch"
        return 1
    fi
    if ! sps_actual_sha=$(sha256sum -- "$sps_staged" 2>/dev/null | awk 'NR == 1 { print $1 }') \
        || [ "$sps_actual_sha" != "$sps_sha" ]; then
        remove_slot_files "$sps_slot"
        echo "ERROR:digest-mismatch"
        return 1
    fi
    if ! sps_identity=$(parse_archive_identity "$sps_type" "$sps_staged" 2>/dev/null); then
        remove_slot_files "$sps_slot"
        echo "ERROR:archive-unparseable ${sps_base}"
        return 1
    fi
    # shellcheck disable=SC2086
    set -- $sps_identity
    if [ $# -ne 3 ]; then
        remove_slot_files "$sps_slot"
        echo "ERROR:archive-unparseable ${sps_base}"
        return 1
    fi
    PKG_ARCHIVE_NAME="$1"
    PKG_ARCHIVE_VERSION="$2"
    PKG_ARCHIVE_ARCH="$3"
    validate_name "$PKG_ARCHIVE_NAME"

    if ! sps_manager=$(resolve_manager_name "$sps_type"); then
        remove_slot_files "$sps_slot"
        echo "ERROR:unsupported-pkg-type"
        return 1
    fi
    case "$sps_type" in
        deb) sps_action="reinstall" ;;
        rpm)
            if ! resolve_rpm_action "$PKG_ARCHIVE_NAME" "INSTALLED $PKG_ARCHIVE_NAME $PKG_ARCHIVE_VERSION $PKG_ARCHIVE_ARCH"; then
                remove_slot_files "$sps_slot"
                return 1
            fi
            sps_action="$RESOLVED_ACTION"
            ;;
    esac

    sps_plan_tmp="${STAGE_DIR}/.meta/${sps_slot}.plan.tmp.$$"
    sps_plan="${STAGE_DIR}/.meta/${sps_slot}.plan"
    if ! {
        printf 'type=%s\n' "$sps_type"
        printf 'manager=%s\n' "$sps_manager"
        printf 'action=%s\n' "$sps_action"
        printf 'extra=%s\n' "$sps_extra"
        printf 'staged_path=%s\n' "$sps_staged"
        printf 'sha256=%s\n' "$sps_sha"
        printf 'bytes=%s\n' "$sps_bytes"
        printf 'pkg_name=%s\n' "$PKG_ARCHIVE_NAME"
        printf 'pkg_version=%s\n' "$PKG_ARCHIVE_VERSION"
        printf 'pkg_arch=%s\n' "$PKG_ARCHIVE_ARCH"
        printf 'dev=%s\n' "$sps_dev"
        printf 'inode=%s\n' "$sps_inode"
        printf 'boot_id=%s\n' "$sps_boot"
        printf 'owner_pid=%s\n' "$sps_caller_pid"
        printf 'owner_starttime=%s\n' "$sps_owner_start"
    } > "$sps_plan_tmp" || ! chmod 0600 "$sps_plan_tmp" || ! mv -T "$sps_plan_tmp" "$sps_plan"; then
        rm -f "$sps_plan_tmp" 2>/dev/null || true
        remove_slot_files "$sps_slot"
        echo "ERROR:stage-dir-invalid"
        return 1
    fi

    # Expose only the staged package bytes to the unprivileged invoking user's group
    # during verification and consent wait when elevated via sudo -n.
    if [ "$HELPER_UID" -eq 0 ] && [ -n "${SUDO_UID:-}" ] && [ "${SUDO_UID}" != "0" ]; then
        case "${SUDO_UID}:${SUDO_GID:-}" in
            *[!0-9:]*|*:)
                remove_slot_files "$sps_slot"
                echo "ERROR:stage-owner-invalid"
                return 1
                ;;
        esac
        if [ "${SUDO_GID:-0}" -le 0 ]; then
            remove_slot_files "$sps_slot"
            echo "ERROR:stage-owner-invalid"
            return 1
        fi
        if ! chown "0:${SUDO_GID}" "$sps_slot_dir" "$sps_staged" \
            || ! chmod 0710 "$sps_slot_dir" \
            || ! chmod 0640 "$sps_staged"; then
            remove_slot_files "$sps_slot"
            echo "ERROR:stage-owner-invalid"
            return 1
        fi
    fi

    STAGED_SLOT="$sps_slot"
    STAGED_PATH="$sps_staged"
    STAGED_ACTION="$sps_action"
    return 0
}

handle_fake_db_install() {
    hf_type="$1"
    hf_path="$2"
    hf_name="$3"
    hf_version="$4"
    hf_arch="$5"
    hf_extra="${6:-}"
    mkdir -p "${FAKE_PKG_DB}/${hf_type}"
    printf 'INSTALLED %s %s %s\n' "$hf_name" "$hf_version" "$hf_arch" > "${FAKE_PKG_DB}/${hf_type}/${hf_name}"
    if [ "$hf_name" = "solstone-journal" ] && [ -n "$FAKE_ROOT" ]; then
        if [ -z "$FAKE_JOURNAL_LAUNCHER" ] || [ ! -x "$FAKE_JOURNAL_LAUNCHER" ]; then
            echo "ERROR:install-failed"
            return 1
        fi
        fake_journal_dir="${FAKE_ROOT}/usr/bin"
        if [ -L "$FAKE_ROOT" ] || [ -L "$fake_journal_dir" ] || [ -L "${fake_journal_dir}/journal" ]; then
            echo "ERROR:install-failed"
            return 1
        fi
        mkdir -p "$fake_journal_dir"
        cp "$FAKE_JOURNAL_LAUNCHER" "${fake_journal_dir}/journal"
        chmod 0755 "${fake_journal_dir}/journal"
    fi
    if [ "$hf_extra" = "no-weak-deps" ]; then
        echo "$hf_path no-weak-deps" >> "${FAKE_PKG_DB}/install.log"
    else
        echo "$hf_path" >> "${FAKE_PKG_DB}/install.log"
    fi
    if ! installed_identity=$(handle_query_pkg "$hf_type" "$hf_name"); then
        echo "ERROR:install-failed"
        return 1
    fi
    if [ "$installed_identity" != "INSTALLED $hf_name $hf_version $hf_arch" ]; then
        echo "ERROR:install-failed"
        return 1
    fi
    echo "OK"
    return 0
}

handle_plan_pkg() {
    hpp_type="$1"
    hpp_path="$2"
    hpp_sha="$3"
    hpp_bytes="$4"
    hpp_caller_pid="$5"
    hpp_extra="${6:-}"
    stage_package_slot "$hpp_type" "$hpp_path" "$hpp_sha" "$hpp_bytes" "$hpp_caller_pid" "$hpp_extra" || return 1
    if ! plan_display=$(package_manager_command plan "$hpp_type" "$STAGED_ACTION" "$STAGED_PATH" "$hpp_extra"); then
        remove_slot_files "$STAGED_SLOT"
        return 1
    fi
    printf 'PLAN %s %s %s %s\n' "$hpp_type" "$STAGED_ACTION" "$STAGED_PATH" "$plan_display"
}

# The profiles use AppArmor 4 syntax. Keep older parsers outside this path.
# Prints nothing and returns 0 when this profile isn't ours to load here.
# Ubuntu blocks these windows with a setting, and with a rule for bwrap that
# systems made from it can have without the setting. That file stays when AppArmor
# is off, and nothing can be loaded then.
activate_app_profile() {
    profile=/usr/share/solstone-linux/apparmor/$1
    active=/etc/apparmor.d/$1
    [ -f "$profile" ] && [ -x /usr/sbin/apparmor_parser ] &&
        [ -f /etc/apparmor.d/abi/4.0 ] && /usr/bin/aa-enabled --quiet 2>/dev/null &&
        { [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ] ||
            [ -e /etc/apparmor.d/bwrap-userns-restrict ]; } || return 0
    # Respect an administrator's existing profile. An existing link must name
    # the precise file installed by this package.
    if [ -L "$active" ]; then
        [ "$(readlink "$active")" = "$profile" ] || return 0
    elif [ -e "$active" ]; then
        return 0
    else
        ln -s "$profile" "$active" || return 1
    fi
    /usr/sbin/apparmor_parser -r "$active" >&2
}

activate_journal_profile() {
    [ "$1:$2" = deb:solstone-linux ] || return 0
    activate_app_profile solstone-linux-journal || { echo "ERROR:journal-profile-load-failed"; return 1; }
    # The tile window's profile never fails the install: without it, tiles
    # say they can't open on this computer and everything else works.
    activate_app_profile solstone-linux-tile ||
        echo "solstone-pkg-helper: the tile window profile did not load" >&2
    return 0
}

verify_and_apply_staged_slot() {
    vas_type="$1"
    vas_path="$2"
    vas_action="$3"
    vas_sha="$4"
    vas_bytes="$5"
    vas_extra="${6:-}"
    vas_log_path="${7:-$vas_path}"
    if ! is_valid_sha256 "$vas_sha" || ! is_valid_pkg_bytes "$vas_bytes"; then
        echo "ERROR:plan-invalid"
        return 1
    fi
    ensure_stage_dir || return 1
    if ! parse_staged_slot_path "$vas_path"; then
        echo "ERROR:stale-plan"
        return 1
    fi
    ACTIVE_APPLY_SLOT="$PARSED_SLOT"

    if ! read_plan_record "$PARSED_PLAN"; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    if ! vas_live_manager=$(resolve_manager_name "$vas_type"); then
        cleanup_apply_slot
        echo "ERROR:unsupported-pkg-type"
        return 1
    fi
    if [ "$PLAN_TYPE" != "$vas_type" ] || [ "$PLAN_MANAGER" != "$vas_live_manager" ] \
        || [ "$PLAN_ACTION" != "$vas_action" ] || [ "$PLAN_EXTRA" != "$vas_extra" ] \
        || [ "$PLAN_STAGED_PATH" != "$vas_path" ]; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    if [ "$PLAN_SHA256" != "$vas_sha" ] || [ "$PLAN_BYTES" != "$vas_bytes" ]; then
        cleanup_apply_slot
        echo "ERROR:digest-mismatch"
        return 1
    fi
    if [ -L "$PARSED_SLOT_DIR" ] || [ ! -d "$PARSED_SLOT_DIR" ] || [ -L "$vas_path" ] || [ ! -f "$vas_path" ]; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    if ! check_dir_owner_and_mode "$PARSED_SLOT_DIR" "$HELPER_UID" 0; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    if ! vas_stat=$(stat -c '%u %h %a %d %i %s' "$vas_path" 2>/dev/null); then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    # shellcheck disable=SC2086
    set -- $vas_stat
    if [ $# -ne 6 ] || [ "$1" != "$HELPER_UID" ] || [ "$2" -ne 1 ]; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    case "$3" in ''|*[!0-7]*) cleanup_apply_slot; echo "ERROR:stale-plan"; return 1 ;; esac
    vas_file_oct="0${3}"
    if [ $(( vas_file_oct & 0022 )) -ne 0 ] || [ "$4" != "$PLAN_DEV" ] || [ "$5" != "$PLAN_INODE" ]; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi
    if [ "$6" != "$vas_bytes" ]; then
        cleanup_apply_slot
        echo "ERROR:digest-mismatch"
        return 1
    fi

    if [ "$ALLOW_TEST_FLAGS" -ne 1 ] || [ "$HELPER_UID" -eq 0 ] || [ ! -d "$FAKE_PKG_DB" ]; then
        refresh_package_index "$vas_type"
    fi

    # Set package-manager-time permissions strictly right before final hash & exec.
    if [ "$HELPER_UID" -eq 0 ]; then
        case "$vas_type" in
            rpm)
                if ! chown 0:0 "$PARSED_SLOT_DIR" "$vas_path" \
                    || ! chmod 0700 "$PARSED_SLOT_DIR" \
                    || ! chmod 0600 "$vas_path"; then
                    cleanup_apply_slot
                    echo "ERROR:stage-dir-invalid"
                    return 1
                fi
                ;;
            deb)
                if ! chown 0:0 "$PARSED_SLOT_DIR" "$vas_path" \
                    || ! chmod 0711 "$PARSED_SLOT_DIR" \
                    || ! chmod 0644 "$vas_path"; then
                    cleanup_apply_slot
                    echo "ERROR:stage-dir-invalid"
                    return 1
                fi
                ;;
        esac
    fi

    if ! vas_actual_bytes=$(stat -c '%s' "$vas_path" 2>/dev/null) || [ "$vas_actual_bytes" != "$vas_bytes" ]; then
        cleanup_apply_slot
        echo "ERROR:digest-mismatch"
        return 1
    fi
    if ! vas_actual_sha=$(sha256sum -- "$vas_path" 2>/dev/null | awk 'NR == 1 { print $1 }') \
        || [ "$vas_actual_sha" != "$vas_sha" ]; then
        cleanup_apply_slot
        echo "ERROR:digest-mismatch"
        return 1
    fi
    if ! vas_identity=$(parse_archive_identity "$vas_type" "$vas_path" 2>/dev/null); then
        cleanup_apply_slot
        echo "ERROR:archive-unparseable ${PARSED_FNAME}"
        return 1
    fi
    # shellcheck disable=SC2086
    set -- $vas_identity
    if [ $# -ne 3 ] || [ "$1" != "$PLAN_PKG_NAME" ] || [ "$2" != "$PLAN_PKG_VERSION" ] || [ "$3" != "$PLAN_PKG_ARCH" ]; then
        cleanup_apply_slot
        echo "ERROR:archive-unparseable ${PARSED_FNAME}"
        return 1
    fi

    case "$vas_type" in
        deb)
            current_action="reinstall"
            ;;
        rpm)
            if ! resolve_rpm_action "$PLAN_PKG_NAME" "INSTALLED $PLAN_PKG_NAME $PLAN_PKG_VERSION $PLAN_PKG_ARCH"; then
                cleanup_apply_slot
                return 1
            fi
            current_action="$RESOLVED_ACTION"
            ;;
    esac
    if [ "$current_action" != "$vas_action" ]; then
        cleanup_apply_slot
        echo "ERROR:stale-plan"
        return 1
    fi

    if [ "$ALLOW_TEST_FLAGS" -eq 1 ] && [ "$HELPER_UID" -ne 0 ] && [ -n "$FAKE_PKG_DB" ] && [ -d "$FAKE_PKG_DB" ]; then
        vas_rc=0
        handle_fake_db_install "$vas_type" "$vas_log_path" "$PLAN_PKG_NAME" "$PLAN_PKG_VERSION" "$PLAN_PKG_ARCH" "$vas_extra" || vas_rc=$?
        cleanup_apply_slot
        return "$vas_rc"
    fi
    if ! package_manager_command exec "$vas_type" "$vas_action" "$vas_path" "$vas_extra"; then
        cleanup_apply_slot
        echo "ERROR:install-failed"
        return 1
    fi
    if ! installed_identity=$(handle_query_pkg "$vas_type" "$PLAN_PKG_NAME"); then
        cleanup_apply_slot
        echo "ERROR:install-failed"
        return 1
    fi
    if [ "$installed_identity" != "INSTALLED $PLAN_PKG_NAME $PLAN_PKG_VERSION $PLAN_PKG_ARCH" ]; then
        cleanup_apply_slot
        echo "ERROR:install-failed"
        return 1
    fi
    if ! activate_journal_profile "$vas_type" "$PLAN_PKG_NAME"; then
        cleanup_apply_slot
        return 1
    fi
    cleanup_apply_slot
    echo "OK"
}

handle_apply_pkg() {
    verify_and_apply_staged_slot "$1" "$2" "$3" "$4" "$5" "${6:-}" "$2"
}

handle_install_pkg() {
    hip_type="$1"
    hip_src="$2"
    hip_sha="$3"
    hip_bytes="$4"
    hip_extra="${5:-}"
    stage_package_slot "$hip_type" "$hip_src" "$hip_sha" "$hip_bytes" "$$" "$hip_extra" || return 1
    verify_and_apply_staged_slot "$hip_type" "$STAGED_PATH" "$STAGED_ACTION" "$hip_sha" "$hip_bytes" "$hip_extra" "$STAGED_PATH"
}

handle_remove_pkg() {
    pkg_type="$1"
    pkg_name="$2"
    validate_name "$pkg_name"

    if [ "$ALLOW_TEST_FLAGS" -eq 1 ] && [ "$HELPER_UID" -ne 0 ] && [ -n "$FAKE_PKG_DB" ] && [ -d "$FAKE_PKG_DB" ]; then
        if ! rm -f "${FAKE_PKG_DB}/${pkg_type}/${pkg_name}" \
            || ! printf '%s\n' "$pkg_name" >> "${FAKE_PKG_DB}/remove.log"; then
            echo "ERROR:remove-failed"
            return 1
        fi
        if [ "$pkg_name" = "solstone-journal" ] && [ -n "$FAKE_ROOT" ]; then
            if ! rm -f "${FAKE_ROOT}/usr/bin/journal"; then
                echo "ERROR:remove-failed"
                return 1
            fi
        fi
        echo "OK"
        return 0
    fi

    if [ "$pkg_type" = "deb" ]; then
        if ! dpkg -r "$pkg_name" >&2; then echo "ERROR:remove-failed"; return 1; fi
        # Each profile is removed on its own: one failing doesn't leave the other.
        unload_failed=0
        for name in solstone-linux-journal solstone-linux-tile; do
            profile=/usr/share/solstone-linux/apparmor/$name
            active=/etc/apparmor.d/$name
            [ "$pkg_name" = solstone-linux ] || continue
            [ "$(readlink "$active" 2>/dev/null)" = "$profile" ] || continue
            # Delete only the registration made for our own package.
            if [ -x /usr/sbin/apparmor_parser ] &&
                grep -qF "$name (" /sys/kernel/security/apparmor/profiles 2>/dev/null; then
                printf 'profile %s {}\n' "$name" | /usr/sbin/apparmor_parser -R >&2 || unload_failed=1
            fi
            # The link goes either way: its target left with the package.
            rm -- "$active" || unload_failed=1
        done
        [ "$unload_failed" = 0 ] || return 1
        echo "OK"
    elif [ "$pkg_type" = "rpm" ]; then
        if ! rpm -e "$pkg_name" >&2; then echo "ERROR:remove-failed"; return 1; fi
        echo "OK"
    else
        echo "ERROR:unsupported-pkg-type" >&2
        exit 1
    fi
}

handle_write_receipt() {
    len="$1"
    case "$len" in
        ''|*[!0-9]*)
            echo "ERROR:invalid-length" >&2
            exit 1
            ;;
    esac

    receipt_dir=$(dirname "$RECEIPT_FILE")
    if [ -L "$receipt_dir" ] || [ -L "$RECEIPT_FILE" ] || [ -d "$RECEIPT_FILE" ] || { [ -e "$RECEIPT_FILE" ] && [ ! -f "$RECEIPT_FILE" ]; }; then
        echo "ERROR:receipt-dest-invalid"
        return 1
    fi
    if ! mkdir -p "$receipt_dir"; then
        echo "ERROR:receipt-dest-invalid"
        return 1
    fi
    if ! chmod 0755 "$receipt_dir"; then
        echo "ERROR:receipt-dest-invalid"
        return 1
    fi

    tmp_file="${RECEIPT_FILE}.tmp.$$"
    if ! head -c "$len" > "$tmp_file"; then
        rm -f "$tmp_file"
        echo "ERROR:receipt-truncated"
        return 1
    fi
    actual_len=$(wc -c < "$tmp_file" | tr -d '[:space:]')
    if [ "$actual_len" != "$len" ]; then
        rm -f "$tmp_file"
        echo "ERROR:receipt-truncated"
        return 1
    fi
    if ! chmod 0644 "$tmp_file" || ! mv -T "$tmp_file" "$RECEIPT_FILE"; then
        rm -f "$tmp_file"
        echo "ERROR:receipt-dest-invalid"
        return 1
    fi
    echo "OK"
}

# Delete the receipt only when it records no component: zero bytes, or a
# header alone. A receipt that still records a component is refused.
handle_delete_receipt() {
    receipt_dir=$(dirname "$RECEIPT_FILE")
    if [ -L "$receipt_dir" ] || [ -L "$RECEIPT_FILE" ] || [ -d "$RECEIPT_FILE" ] || { [ -e "$RECEIPT_FILE" ] && [ ! -f "$RECEIPT_FILE" ]; }; then
        echo "ERROR:receipt-dest-invalid"
        return 1
    fi
    if [ -e "$RECEIPT_FILE" ]; then
        if grep -q '^\[component:' "$RECEIPT_FILE"; then
            echo "ERROR:receipt-not-empty"
            return 1
        elif [ "$?" -ne 1 ]; then
            echo "ERROR:receipt-read-failed"
            return 1
        fi
    fi
    if ! rm -f "$RECEIPT_FILE"; then
        echo "ERROR:receipt-dest-invalid"
        return 1
    fi
    echo "OK"
}

handle_read_receipt() {
    if [ ! -e "$RECEIPT_FILE" ] && [ ! -L "$RECEIPT_FILE" ]; then
        return 0
    fi
    if [ -L "$RECEIPT_FILE" ] || [ ! -f "$RECEIPT_FILE" ] || ! cat "$RECEIPT_FILE"; then
        echo "ERROR:receipt-read-failed"
        return 1
    fi
}

# Main command processing loop.
acquire_lock

while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    # Reject shell metacharacters in command line.
    case "$line" in
        *\;*|*\&*|*\|*|*\`*|*\$*|*\(*|*\)*|*\<*|*\>*|*\\*)
            echo "ERROR:metacharacters-rejected" >&2
            exit 1
            ;;
    esac

    # shellcheck disable=SC2086
    set -- $line
    opcode="${1:-}"

    case "$opcode" in
        PING)
            if [ $# -ne 1 ]; then
                echo "ERROR:invalid-ping-operands" >&2
                exit 1
            fi
            echo "PONG"
            ;;
        SWEEP_PKG_STAGE)
            if [ $# -ne 2 ]; then
                echo "ERROR:invalid-sweep-operands" >&2
                exit 1
            fi
            handle_sweep_pkg_stage "$2"
            ;;
        CLEAN_PKG_STAGE)
            if [ $# -ne 3 ]; then
                echo "ERROR:invalid-clean-operands" >&2
                exit 1
            fi
            handle_clean_pkg_stage "$2" "$3"
            ;;
        QUERY_PKG)
            if [ $# -ne 3 ]; then
                echo "ERROR:invalid-query-operands" >&2
                exit 1
            fi
            handle_query_pkg "$2" "$3"
            ;;
        INSTALL_PKG)
            if [ $# -eq 5 ]; then
                handle_install_pkg "$2" "$3" "$4" "$5"
            elif [ $# -eq 6 ] && [ "$6" = "no-weak-deps" ]; then
                handle_install_pkg "$2" "$3" "$4" "$5" "$6"
            else
                echo "ERROR:invalid-install-operands" >&2
                exit 1
            fi
            ;;
        PLAN_PKG)
            if [ $# -eq 6 ]; then
                handle_plan_pkg "$2" "$3" "$4" "$5" "$6"
            elif [ $# -eq 7 ] && [ "$7" = "no-weak-deps" ]; then
                handle_plan_pkg "$2" "$3" "$4" "$5" "$6" "$7"
            else
                echo "ERROR:invalid-plan-operands" >&2
                exit 1
            fi
            ;;
        APPLY_PKG)
            if [ $# -eq 6 ]; then
                extra_opt=""
            elif [ $# -eq 7 ] && [ "$7" = "no-weak-deps" ]; then
                extra_opt="$7"
            else
                echo "ERROR:invalid-apply-operands" >&2
                exit 1
            fi
            case "$2" in
                deb)
                    if [ "$4" != "reinstall" ]; then
                        echo "ERROR:invalid-apply-operands" >&2
                        exit 1
                    fi
                    ;;
                rpm)
                    case "$4" in
                        install|reinstall) ;;
                        *)
                            echo "ERROR:invalid-apply-operands" >&2
                            exit 1
                            ;;
                    esac
                    ;;
                *)
                    echo "ERROR:invalid-apply-operands" >&2
                    exit 1
                    ;;
            esac
            if [ -n "$extra_opt" ]; then
                handle_apply_pkg "$2" "$3" "$4" "$5" "$6" "$extra_opt"
            else
                handle_apply_pkg "$2" "$3" "$4" "$5" "$6"
            fi
            ;;
        REMOVE_PKG)
            if [ $# -ne 3 ]; then
                echo "ERROR:invalid-remove-operands" >&2
                exit 1
            fi
            handle_remove_pkg "$2" "$3"
            ;;
        WRITE_ETC_RECEIPT)
            if [ $# -ne 2 ]; then
                echo "ERROR:invalid-write-receipt-operands" >&2
                exit 1
            fi
            handle_write_receipt "$2"
            ;;
        DELETE_ETC_RECEIPT)
            if [ $# -ne 1 ]; then
                echo "ERROR:invalid-delete-receipt-operands" >&2
                exit 1
            fi
            handle_delete_receipt
            ;;
        READ_ETC_RECEIPT)
            if [ $# -ne 1 ]; then
                echo "ERROR:invalid-read-receipt-operands" >&2
                exit 1
            fi
            handle_read_receipt
            ;;
        *)
            echo "ERROR:unknown-opcode:$opcode" >&2
            exit 1
            ;;
    esac
done
SOLSTONE_RUNTIME_FILE_0_END
    then report_exit refusal runtime-unavailable "$(solstone_msg 116)"; fi
    chmod 0700 "$BUNDLED_RUNTIME/helpers/solstone-pkg-helper.sh" || report_exit refusal runtime-unavailable "$(solstone_msg 62)"
    mkdir -p "$BUNDLED_RUNTIME/handlers/desktop/v1" || report_exit refusal runtime-unavailable "$(solstone_msg 100)"
    if ! cat > "$BUNDLED_RUNTIME/handlers/desktop/v1/install-desktop" <<'SOLSTONE_RUNTIME_FILE_1_END'
#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc

set -eu

PREFIX="${SOLSTONE_INSTALL_PREFIX:-$HOME/.local}"
BINARY=""
NO_START=0
NO_PATH=0
ROUTE=""
ROLE=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --prefix) [ "$#" -ge 2 ] || exit 2; PREFIX="$2"; shift 2 ;;
        --binary) [ "$#" -ge 2 ] || exit 2; BINARY="$2"; shift 2 ;;
        --route) [ "$#" -ge 2 ] || exit 2; ROUTE="$2"; shift 2 ;;
        --role) [ "$#" -ge 2 ] || exit 2; ROLE="$2"; shift 2 ;;
        --no-start) NO_START=1; shift ;;
        --no-path) NO_PATH=1; shift ;;
        *) exit 2 ;;
    esac
done

case "$ROLE" in desktop|tmux) ;; *) exit 2 ;; esac
[ "$ROUTE" = "tree" ] && [ -x "$BINARY" ] || exit 2

if [ "$NO_PATH" -eq 0 ]; then
    CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
    ENV_DIR="${CONFIG_HOME}/solstone"
    ENV_FILE="${ENV_DIR}/env"
    if [ -L "$ENV_FILE" ] || { [ -e "$ENV_FILE" ] && [ ! -f "$ENV_FILE" ]; }; then
        exit 1
    fi
    if [ ! -e "$ENV_FILE" ] || grep -q '^### SOLSTONE-PLATFORM-MANAGED: \(desktop\|tmux\|platform\)-v1-path ###$' "$ENV_FILE"; then
        mkdir -p "$ENV_DIR"
        cat <<EOF > "$ENV_FILE"
### SOLSTONE-PLATFORM-MANAGED: platform-v1-path ###
case ":\${PATH}:" in
    *:"${PREFIX}/bin":*) ;;
    *) export PATH="${PREFIX}/bin:\${PATH}" ;;
esac
EOF
        chmod 0644 "$ENV_FILE"
    fi
fi

LAUNCHER_MARK="X-Solstone-Installer=platform-v1"

# The window's launcher lives inside the unpacked tree, where no app menu looks.
# Publish a copy in the owner's applications folder with an absolute Exec, so
# the menu entry works before the shell PATH change takes effect.
if [ "$ROLE" = desktop ]; then
    # A fresh install passes the unpacked binary; a converged one passes the
    # public link. Exec always uses the public link, which tracks upgrades.
    if [ -L "$BINARY" ]; then TREE_BIN=$(readlink "$BINARY" 2>/dev/null || true); else TREE_BIN="$BINARY"; fi
    TREE_DIR=${TREE_BIN%/bin/*}
    PUBLIC_BIN="${PREFIX}/bin/solstone-linux"
    SOURCE_LAUNCHER="${TREE_DIR}/share/applications/org.solpbc.solstone.Window.desktop"
    APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    LAUNCHER="${APPS_DIR}/org.solpbc.solstone.Window.desktop"
    ICON="${TREE_DIR}/share/icons/hicolor/256x256/apps/solstone-observer.png"
    if [ -n "$TREE_BIN" ] && [ -f "$SOURCE_LAUNCHER" ] && [ ! -L "$LAUNCHER" ] \
        && { [ ! -e "$LAUNCHER" ] || grep -qx "$LAUNCHER_MARK" "$LAUNCHER"; }; then
        # Best effort: a menu entry that can't be written never fails the install.
        LAUNCHER_NEXT="${LAUNCHER}.next.$$"
        if mkdir -p "$APPS_DIR" 2>/dev/null && {
            while IFS= read -r line || [ -n "$line" ]; do
                case "$line" in
                    Exec=*) printf 'Exec="%s" window %%u\n' "$PUBLIC_BIN" ;;
                    Icon=*) if [ -f "$ICON" ]; then printf 'Icon=%s\n' "$ICON"; else printf '%s\n' "$line"; fi ;;
                    "$LAUNCHER_MARK") ;;
                    *) printf '%s\n' "$line" ;;
                esac
            done < "$SOURCE_LAUNCHER"
            printf '%s\n' "$LAUNCHER_MARK"
        } > "$LAUNCHER_NEXT" 2>/dev/null && chmod 0644 "$LAUNCHER_NEXT" && mv -f "$LAUNCHER_NEXT" "$LAUNCHER"; then
            # Tells the desktop this app opens solstone: links. Without it a clicked
            # link goes nowhere and pasting still works, so a missing tool isn't a failure.
            if command -v update-desktop-database >/dev/null 2>&1; then
                update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
            fi
        else
            rm -f "$LAUNCHER_NEXT" 2>/dev/null || true
        fi
    fi
fi

if [ "$NO_START" -eq 0 ]; then
    # PATH or launcher setup can fail before this service needs rollback.
    if [ -n "${SOLSTONE_SERVICE_ROLLBACK:-}" ]; then
        mv -Tf -- "$SOLSTONE_SERVICE_ROLLBACK/prepared-$ROLE" "$SOLSTONE_SERVICE_ROLLBACK/attempted-$ROLE"
        unset SOLSTONE_SERVICE_ROLLBACK
    fi
    "$BINARY" install-service >&2
fi
SOLSTONE_RUNTIME_FILE_1_END
    then report_exit refusal runtime-unavailable "$(solstone_msg 116)"; fi
    chmod 0700 "$BUNDLED_RUNTIME/handlers/desktop/v1/install-desktop" || report_exit refusal runtime-unavailable "$(solstone_msg 62)"
    mkdir -p "$BUNDLED_RUNTIME/handlers/desktop/v1" || report_exit refusal runtime-unavailable "$(solstone_msg 100)"
    if ! cat > "$BUNDLED_RUNTIME/handlers/desktop/v1/uninstall-desktop-service" <<'SOLSTONE_RUNTIME_FILE_2_END'
#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc

set -eu

PREFIX="${SOLSTONE_INSTALL_PREFIX:-$HOME/.local}"
BINARY=""
ROUTE=""
ROLE=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --prefix) [ "$#" -ge 2 ] || exit 2; PREFIX="$2"; shift 2 ;;
        --binary) [ "$#" -ge 2 ] || exit 2; BINARY="$2"; shift 2 ;;
        --route) [ "$#" -ge 2 ] || exit 2; ROUTE="$2"; shift 2 ;;
        --role) [ "$#" -ge 2 ] || exit 2; ROLE="$2"; shift 2 ;;
        *) exit 2 ;;
    esac
done

case "$ROLE" in desktop) NAME=solstone-linux ;; tmux) NAME=solstone-tmux ;; *) exit 2 ;; esac
[ -n "$BINARY" ] || BINARY="${PREFIX}/bin/${NAME}"
[ "$ROUTE" = "tree" ] && [ -x "$BINARY" ] || exit 2
"$BINARY" uninstall-service >&2

# Remove the app-menu launcher only when the desktop install handler wrote it.
if [ "$ROLE" = desktop ]; then
    LAUNCHER="${XDG_DATA_HOME:-$HOME/.local/share}/applications/org.solpbc.solstone.Window.desktop"
    if [ -f "$LAUNCHER" ] && [ ! -L "$LAUNCHER" ] && grep -qx 'X-Solstone-Installer=platform-v1' "$LAUNCHER"; then
        rm -f "$LAUNCHER"
        if command -v update-desktop-database >/dev/null 2>&1; then
            update-desktop-database "${LAUNCHER%/*}" >/dev/null 2>&1 || true
        fi
    fi
fi
SOLSTONE_RUNTIME_FILE_2_END
    then report_exit refusal runtime-unavailable "$(solstone_msg 116)"; fi
    chmod 0700 "$BUNDLED_RUNTIME/handlers/desktop/v1/uninstall-desktop-service" || report_exit refusal runtime-unavailable "$(solstone_msg 62)"
    mkdir -p "$BUNDLED_RUNTIME/handlers/tmux/v1" || report_exit refusal runtime-unavailable "$(solstone_msg 100)"
    if ! cat > "$BUNDLED_RUNTIME/handlers/tmux/v1/install-tmux" <<'SOLSTONE_RUNTIME_FILE_3_END'
#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc

set -eu

PREFIX="${SOLSTONE_INSTALL_PREFIX:-$HOME/.local}"
BINARY=""
NO_START=0
NO_PATH=0
ROUTE=""
ROLE=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --prefix) [ "$#" -ge 2 ] || exit 2; PREFIX="$2"; shift 2 ;;
        --binary) [ "$#" -ge 2 ] || exit 2; BINARY="$2"; shift 2 ;;
        --route) [ "$#" -ge 2 ] || exit 2; ROUTE="$2"; shift 2 ;;
        --role) [ "$#" -ge 2 ] || exit 2; ROLE="$2"; shift 2 ;;
        --no-start) NO_START=1; shift ;;
        --no-path) NO_PATH=1; shift ;;
        *) exit 2 ;;
    esac
done

case "$ROLE" in desktop|tmux) ;; *) exit 2 ;; esac
[ "$ROUTE" = "tree" ] && [ -x "$BINARY" ] || exit 2

if [ "$NO_PATH" -eq 0 ]; then
    CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
    ENV_DIR="${CONFIG_HOME}/solstone"
    ENV_FILE="${ENV_DIR}/env"
    if [ -L "$ENV_FILE" ] || { [ -e "$ENV_FILE" ] && [ ! -f "$ENV_FILE" ]; }; then
        exit 1
    fi
    if [ ! -e "$ENV_FILE" ] || grep -q '^### SOLSTONE-PLATFORM-MANAGED: \(desktop\|tmux\|platform\)-v1-path ###$' "$ENV_FILE"; then
        mkdir -p "$ENV_DIR"
        cat <<EOF > "$ENV_FILE"
### SOLSTONE-PLATFORM-MANAGED: platform-v1-path ###
case ":\${PATH}:" in
    *:"${PREFIX}/bin":*) ;;
    *) export PATH="${PREFIX}/bin:\${PATH}" ;;
esac
EOF
        chmod 0644 "$ENV_FILE"
    fi
fi

LAUNCHER_MARK="X-Solstone-Installer=platform-v1"

# The window's launcher lives inside the unpacked tree, where no app menu looks.
# Publish a copy in the owner's applications folder with an absolute Exec, so
# the menu entry works before the shell PATH change takes effect.
if [ "$ROLE" = desktop ]; then
    # A fresh install passes the unpacked binary; a converged one passes the
    # public link. Exec always uses the public link, which tracks upgrades.
    if [ -L "$BINARY" ]; then TREE_BIN=$(readlink "$BINARY" 2>/dev/null || true); else TREE_BIN="$BINARY"; fi
    TREE_DIR=${TREE_BIN%/bin/*}
    PUBLIC_BIN="${PREFIX}/bin/solstone-linux"
    SOURCE_LAUNCHER="${TREE_DIR}/share/applications/org.solpbc.solstone.Window.desktop"
    APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    LAUNCHER="${APPS_DIR}/org.solpbc.solstone.Window.desktop"
    ICON="${TREE_DIR}/share/icons/hicolor/256x256/apps/solstone-observer.png"
    if [ -n "$TREE_BIN" ] && [ -f "$SOURCE_LAUNCHER" ] && [ ! -L "$LAUNCHER" ] \
        && { [ ! -e "$LAUNCHER" ] || grep -qx "$LAUNCHER_MARK" "$LAUNCHER"; }; then
        # Best effort: a menu entry that can't be written never fails the install.
        LAUNCHER_NEXT="${LAUNCHER}.next.$$"
        if mkdir -p "$APPS_DIR" 2>/dev/null && {
            while IFS= read -r line || [ -n "$line" ]; do
                case "$line" in
                    Exec=*) printf 'Exec="%s" window %%u\n' "$PUBLIC_BIN" ;;
                    Icon=*) if [ -f "$ICON" ]; then printf 'Icon=%s\n' "$ICON"; else printf '%s\n' "$line"; fi ;;
                    "$LAUNCHER_MARK") ;;
                    *) printf '%s\n' "$line" ;;
                esac
            done < "$SOURCE_LAUNCHER"
            printf '%s\n' "$LAUNCHER_MARK"
        } > "$LAUNCHER_NEXT" 2>/dev/null && chmod 0644 "$LAUNCHER_NEXT" && mv -f "$LAUNCHER_NEXT" "$LAUNCHER"; then
            # Tells the desktop this app opens solstone: links. Without it a clicked
            # link goes nowhere and pasting still works, so a missing tool isn't a failure.
            if command -v update-desktop-database >/dev/null 2>&1; then
                update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
            fi
        else
            rm -f "$LAUNCHER_NEXT" 2>/dev/null || true
        fi
    fi
fi

if [ "$NO_START" -eq 0 ]; then
    # PATH or launcher setup can fail before this service needs rollback.
    if [ -n "${SOLSTONE_SERVICE_ROLLBACK:-}" ]; then
        mv -Tf -- "$SOLSTONE_SERVICE_ROLLBACK/prepared-$ROLE" "$SOLSTONE_SERVICE_ROLLBACK/attempted-$ROLE"
        unset SOLSTONE_SERVICE_ROLLBACK
    fi
    "$BINARY" install-service >&2
fi
SOLSTONE_RUNTIME_FILE_3_END
    then report_exit refusal runtime-unavailable "$(solstone_msg 116)"; fi
    chmod 0700 "$BUNDLED_RUNTIME/handlers/tmux/v1/install-tmux" || report_exit refusal runtime-unavailable "$(solstone_msg 62)"
    mkdir -p "$BUNDLED_RUNTIME/handlers/tmux/v1" || report_exit refusal runtime-unavailable "$(solstone_msg 100)"
    if ! cat > "$BUNDLED_RUNTIME/handlers/tmux/v1/uninstall-tmux-service" <<'SOLSTONE_RUNTIME_FILE_4_END'
#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc

set -eu

PREFIX="${SOLSTONE_INSTALL_PREFIX:-$HOME/.local}"
BINARY=""
ROUTE=""
ROLE=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --prefix) [ "$#" -ge 2 ] || exit 2; PREFIX="$2"; shift 2 ;;
        --binary) [ "$#" -ge 2 ] || exit 2; BINARY="$2"; shift 2 ;;
        --route) [ "$#" -ge 2 ] || exit 2; ROUTE="$2"; shift 2 ;;
        --role) [ "$#" -ge 2 ] || exit 2; ROLE="$2"; shift 2 ;;
        *) exit 2 ;;
    esac
done

case "$ROLE" in desktop) NAME=solstone-linux ;; tmux) NAME=solstone-tmux ;; *) exit 2 ;; esac
[ -n "$BINARY" ] || BINARY="${PREFIX}/bin/${NAME}"
[ "$ROUTE" = "tree" ] && [ -x "$BINARY" ] || exit 2
"$BINARY" uninstall-service >&2

# Remove the app-menu launcher only when the desktop install handler wrote it.
if [ "$ROLE" = desktop ]; then
    LAUNCHER="${XDG_DATA_HOME:-$HOME/.local/share}/applications/org.solpbc.solstone.Window.desktop"
    if [ -f "$LAUNCHER" ] && [ ! -L "$LAUNCHER" ] && grep -qx 'X-Solstone-Installer=platform-v1' "$LAUNCHER"; then
        rm -f "$LAUNCHER"
        if command -v update-desktop-database >/dev/null 2>&1; then
            update-desktop-database "${LAUNCHER%/*}" >/dev/null 2>&1 || true
        fi
    fi
fi
SOLSTONE_RUNTIME_FILE_4_END
    then report_exit refusal runtime-unavailable "$(solstone_msg 116)"; fi
    chmod 0700 "$BUNDLED_RUNTIME/handlers/tmux/v1/uninstall-tmux-service" || report_exit refusal runtime-unavailable "$(solstone_msg 62)"
    EMBEDDED_PKG_HELPER_SHA256="349ad14daee48191b58bdadf52dfb9b22d82ff849557d2b1eab9ff8b2a56c9d0"
}

# BEGIN shared install_hint
# One copy lives in solstone helpers/install-hint.sh (embedded into install.sh),
# the other in solstone-journal core/distribution/install.sh. Keep the two
# byte-identical: both repositories pin the same SHA-256 of this block.
install_hint() {
	_hint_pkg=$1
	_hint_file=${2:-/etc/os-release}
	_hint_id=
	_hint_like=
	_hint_version=
	if [ -r "$_hint_file" ]; then
		_hint_id=$(awk -F= '$1 == "ID" {gsub(/^"|"$/, "", $2); print $2; exit}' "$_hint_file")
		_hint_like=$(awk -F= '$1 == "ID_LIKE" {gsub(/^"|"$/, "", $2); print $2; exit}' "$_hint_file")
		_hint_version=$(awk -F= '$1 == "VERSION_ID" {gsub(/^"|"$/, "", $2); print $2; exit}' "$_hint_file")
	fi
	case "${_hint_id}:${_hint_version}:${_hint_pkg}" in
	ubuntu:22.04:minisign)
		printf '%s' 'install minisign from https://jedisct1.github.io/minisign/'
		return
		;;
	esac
	case " ${_hint_id} " in
	" fedora ") _hint_family=fedora ;;
	" rhel ") _hint_family=rhel ;;
	*)
		case " ${_hint_id} ${_hint_like} " in
		*" debian "* | *" ubuntu "*) _hint_family=debian ;;
		*" rhel "* | *" centos "*) _hint_family=el ;;
		*" fedora "*) _hint_family=fedora ;;
		*" arch "*) _hint_family=arch ;;
		*" suse "* | *" opensuse "*) _hint_family=suse ;;
		*) _hint_family= ;;
		esac
		;;
	esac
	case "${_hint_family}:${_hint_pkg}" in
	debian:*) printf 'sudo apt install %s' "$_hint_pkg" ;;
	fedora:*) printf 'sudo dnf install %s' "$_hint_pkg" ;;
	el:minisign) printf '%s' "sudo dnf install epel-release && sudo dnf install minisign" ;;
	rhel:minisign) printf '%s' "enable EPEL (https://docs.fedoraproject.org/en-US/epel/) and run sudo dnf install minisign" ;;
	el:* | rhel:*) printf 'sudo dnf install %s' "$_hint_pkg" ;;
	arch:*) printf 'sudo pacman -S %s' "$_hint_pkg" ;;
	suse:*) printf 'sudo zypper install %s' "$_hint_pkg" ;;
	*) printf 'install %s from your distribution'"'"'s packages' "$_hint_pkg" ;;
	esac
}
# END shared install_hint
select_minisign() {
	MINISIGN=$(command -v minisign 2>/dev/null) && [ -x "$MINISIGN" ] && return 0
	[ "$3" = online ] || return 1

	case "$1" in
	x86_64) _ms_sha=2c74dffcc1c9a5ee55957c60971998ace2b89f22585631594ec2152c588af8db ;;
	aarch64) _ms_sha=cec9f88be8c975af76854a53b4d49c3d257feae38d916edb0d16fb55aacd3000 ;;
	*) return 1 ;;
	esac
	_ms_dir="$2/verifier"
	_ms_file="$_ms_dir/minisign"
	_ms_url="https://solstone.app/install-tools/minisign/0.12/$1/minisign"
	mkdir -m 0700 "$_ms_dir" || return 1
	(
		ulimit -f 1024 || exit 1
		if command -v curl >/dev/null 2>&1; then
			_ms_status=$(curl -q --proto '=https' -fsS --connect-timeout 10 --max-time 60 \
				-o "$_ms_file" -w '%{http_code}' "$_ms_url") && [ "$_ms_status" = 200 ]
		else
			wget --no-config --https-only --max-redirect=0 --tries=2 --timeout=30 -q -O "$_ms_file" "$_ms_url"
		fi
	) || return 1
	_ms_actual=$(digest_file "$_ms_file") || return 1
	[ "$_ms_actual" = "$_ms_sha" ] || return 1
	chmod 0700 "$_ms_file" || return 1
	MINISIGN=$_ms_file
	PATH="$_ms_dir:$PATH"
	export PATH
}

OPT_COMPONENTS=""
OPT_UPGRADE=0
OPT_LANE="release"
OPT_VERSION=""
OPT_ROUTE="tree"
OPT_ROUTE_EXPLICIT=0
PKG_VARIANT=""
OPT_PREFIX="${HOME}/.local"
OPT_ORIGIN="${DEFAULT_ORIGIN}"
OPT_DRY_RUN=0
OPT_NON_INTERACTIVE=0
OPT_CONFIRM_PACKAGE_COMMAND=0
OPT_YES=0
OPT_NO_START=0
OPT_NO_START_COMPONENTS=""
ORIG_OPT_NO_START=""
TREE_MORE_PENDING=0
OPT_NO_PATH=0
OPT_NO_AUTO_UPDATE=0
AUTO_UPDATE_FRESH=0
DESKTOP_AUTO=none
OPT_LIST=0
OPT_JSON=0
OPT_UNINSTALL=0
OPT_NOTICES_JSON="[]"
OPT_PREFIX_EXPLICIT=0
OPT_ORIGIN_EXPLICIT=0
OPT_LANE_EXPLICIT=0
OPT_PQ_VERIFIER=""
OPT_PQ_TRUST=""
OPT_PQ_OFFER=""
OPT_PQ_STATE_DIR=""
PQ_ACTIVE=0
PQ_DESKTOP=""
PQ_DESKTOP_PENDING=""
RESUME_NATIVE_REMOVAL=0
PQ_RECOVERED=""
PQ_RECOVERY_FILE=""
PQ_RECOVERY_DIGEST=""
PQ_VERIFIER=""
PQ_TRUST=""
PQ_OFFER=""
PQ_STATE_DIR=""
PQ_STATE_OWNER_UID=""
PQ_TRUST_DROP_DIR=""
MINISIGN_MODE="cli"
STANDALONE_PREFIX="${HOME}/.local/solstone-journal"
JOURNAL_PREFIX=""
STANDALONE_MOVE=0
STANDALONE_ROLE=""
STANDALONE_VERSION=""
STANDALONE_NO_START=0
STANDALONE_NO_PATH=0
MOVE_RECEIPT_ACTIVE=0
MOVE_RECEIPT_SNAPSHOT=""
ADOPT_PACKAGE_COMPONENTS=""
ADOPT_PACKAGE_REPLACE=""
TMUX_MOVE_STATUS=""
TMUX_MOVE_REASON=""
TMUX_MOVE_NO_REMEDY=0
TMUX_MOVE_ACTIVE=0
TMUX_OLD_ROUTE=""
TMUX_OLD_PREFIX=""
TMUX_OLD_PKG_NAME=""
MOVE_DESKTOP_ROUTE=""
MOVE_DESKTOP_FRESH=0
MOVE_DESKTOP_PREFIX=""
MOVE_DESKTOP_NO_START=0
MOVE_DESKTOP_NO_PATH=0
MOVE_DESKTOP_STEP=0
MOVE_DESKTOP_WRITTEN=0
MOVE_PACKAGE_DECLINED=0
TMUX_MARKER_FILE=""
HEADLESS_FRESH_MOVE=0
TMUX_MOVE_FRESH_DESKTOP=0
DESKTOP_PREFLIGHT_DONE=0
PKG_EXTRA_OPT=""
MOVE_ROOT_CODE=""
MOVE_ROOT_MESSAGE=""
EMBEDDED_PKG_HELPER_SHA256=""
ACTIVE_STAGED_PKG=""
EXPECTED_STAGE_DIR="/var/cache/solstone/pkg-stage"
PACKAGE_MORE_PENDING=0
MUTATION_STARTED=0
MUTATION_AMBIGUOUS=0
PC_HAS_ADOPT_PRIOR=0
PC_ADOPT_PRIOR_ROLE=""
PC_ADOPT_PRIOR_ROUTE=""
PC_ADOPT_PRIOR_NAME=""
PC_ADOPT_PRIOR_VERSION=""
PC_ADOPT_PRIOR_ARCH=""

SCRATCH_DIR=""
SELECTED_COMPONENTS=""
REPORT_COMPONENTS=""
UNCHANGED_COMPONENTS=""
SUCCEEDED_COMPONENTS=""
REMOVED_COMPONENTS=""
ATTEMPTED_COMPONENTS=""
TREE_SELECTED_COMPONENTS=""
PACKAGE_SELECTED_COMPONENTS=""
RESOLVED_VERSION=""
HOST_ARCH=""
HOST_OS=""
FETCH_TOOL=""
CURL_RETRY_ALL_ERRORS=""
CURL_RETRY_ALL_ERRORS_CHECKED=0
TREE_FD=8
PKG_FD=9
PACKAGE_HELPER_READY=0
TREE_TXN_ACTIVE=0
TREE_CREATED_ROOT=""
TREE_STAGE=""
NATIVE_COMMITTED=0
NATIVE_ATTEMPTED=0

: "${EMBEDDED_MIN_INSTALLER_REVISION}" "${PLATFORM_KEY_ID}" "${JOURNAL_KEY_ID}" "${DESKTOP_KEY_ID}" "${TMUX_KEY_ID}" "${JOURNAL_PUBKEY}" "${DESKTOP_PUBKEY}" "${TMUX_PUBKEY}" "${TREE_FD}" "${PKG_FD}"

log_err() {
    if [ "$OPT_JSON" -eq 0 ]; then
        printf "ERROR: %s\n" "$1" >&2
    fi
}

log_info() {
    if [ "$OPT_JSON" -eq 0 ]; then
        printf "%s\n" "$1" >&2
    fi
}

add_notice() {
    log_info "$1"
    an_json=$(json_string "$1")
    case "$OPT_NOTICES_JSON" in
        "[]") OPT_NOTICES_JSON="[$an_json]" ;;
        *) OPT_NOTICES_JSON="${OPT_NOTICES_JSON%]},$an_json]" ;;
    esac
}

mark_mutation_started() {
    MUTATION_STARTED=1
    if [ -n "${SCRATCH_DIR:-}" ] && [ -d "$SCRATCH_DIR" ]; then
        : > "${SCRATCH_DIR}/.mutation-started" 2>/dev/null || true
    fi
}

mark_mutation_ambiguous() {
    MUTATION_STARTED=1
    MUTATION_AMBIGUOUS=1
    if [ -n "${SCRATCH_DIR:-}" ] && [ -d "$SCRATCH_DIR" ]; then
        : > "${SCRATCH_DIR}/.mutation-started" 2>/dev/null || true
        : > "${SCRATCH_DIR}/.mutation-ambiguous" 2>/dev/null || true
    fi
}

current_mutation_state() {
    if [ "${MUTATION_AMBIGUOUS:-0}" -eq 1 ] \
        || { [ -n "${SCRATCH_DIR:-}" ] && [ -f "${SCRATCH_DIR}/.mutation-ambiguous" ]; }; then
        printf 'ambiguous'
    elif [ "${MUTATION_STARTED:-0}" -eq 1 ] \
        || { [ -n "${SCRATCH_DIR:-}" ] && [ -f "${SCRATCH_DIR}/.mutation-started" ]; } \
        || [ -n "${SUCCEEDED_COMPONENTS:-}" ] \
        || [ -n "${REMOVED_COMPONENTS:-}" ]; then
        printf 'started'
    else
        printf 'none'
    fi
}

cleanup_tree_stage() {
    [ -n "$TREE_STAGE" ] || return 0
    if [ ! -e "$TREE_STAGE/prior" ] && [ ! -L "$TREE_STAGE/prior" ]; then
        rm -rf -- "$TREE_STAGE" || return 1
    fi
    TREE_STAGE=""
}

cleanup_scratch() {
    cleanup_tree_stage
    if [ -n "${ACTIVE_STAGED_PKG:-}" ]; then
        cs_staged="$ACTIVE_STAGED_PKG"
        ACTIVE_STAGED_PKG=""
        if [ "${PACKAGE_HELPER_READY:-0}" -eq 1 ] && [ -n "${helper_bin:-}" ] && [ -f "$helper_bin" ]; then
            printf 'CLEAN_PKG_STAGE %s %s\n' "$cs_staged" "$$" | run_pkg_helper >/dev/null 2>&1 || true
        fi
    fi
    if [ -n "${PQ_TRUST_DROP_DIR:-}" ] && [ -d "$PQ_TRUST_DROP_DIR" ]; then
        rm -rf -- "$PQ_TRUST_DROP_DIR" 2>/dev/null || true
        PQ_TRUST_DROP_DIR=""
    fi
    if [ -n "$SCRATCH_DIR" ] && [ -d "$SCRATCH_DIR" ]; then
        rm -rf "$SCRATCH_DIR" 2>/dev/null || true
    fi
}

json_string() {
    printf '%s\n' "$1" | LC_ALL=C awk '
        BEGIN { printf "\""; for (i=1; i<32; i++) controls[sprintf("%c",i)]=i }
        { if (NR>1) printf "\\n"; for (i=1;i<=length($0);i++) {
            c=substr($0,i,1)
            if (c=="\"") printf "\\\""
            else if (c=="\\") printf "\\\\"
            else if (c in controls) printf "\\u%04x", controls[c]
            else printf "%s", c
        }}
        END { printf "\"" }
    '
}

shell_quote() {
    printf "'"
    printf '%s' "$1" | sed "s/'/'\\\\''/g"
    printf "'"
}

native_recovery() {
    nr_role=journal
    for nr_component in $1; do
        case "$nr_component" in journal|cli) nr_role="$nr_component" ;; esac
    done
    nr_base="${SCRATCH_DIR}/manifest/components/journal"
    nr_url=$(cat "$nr_base/provenance/bootstrap/url") || return 1
    nr_sha=$(cat "$nr_base/provenance/bootstrap/sha256") || return 1
    nr_version=$(cat "$nr_base/version") || return 1
    printf 'curl -fsSL %s -o journal-install.sh && ' "$(shell_quote "$nr_url")"
    printf "printf '%%s  %%s\\\\n' %s journal-install.sh | sha256sum -c - && " "$(shell_quote "$nr_sha")"
    printf 'sh journal-install.sh'
    set -- --prefix "${JOURNAL_PREFIX:-$OPT_PREFIX}" --role "$nr_role" --version "$nr_version" --origin "$OPT_ORIGIN" --lane "$OPT_LANE" --upgrade
    [ "$OPT_NO_START" -eq 0 ] || set -- "$@" --no-start
    [ "$OPT_NO_PATH" -eq 0 ] || set -- "$@" --no-path
    for nr_arg do printf ' %s' "$(shell_quote "$nr_arg")"; done
}

is_headless_session() {
    if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
        return 1
    fi
    if systemctl is-active --quiet display-manager.service 2>/dev/null; then
        return 1
    fi
    return 0
}

print_tmux_remedy() {
    ptr_tree=$(tree_receipt_path)
    ptr_package=$(package_receipt_path)

    ptr_pkg_all_complete=1
    if [ -f "$ptr_package" ] && [ -s "$ptr_package" ]; then
        if grep -q '^phase=' "$ptr_package"; then
            if grep '^phase=' "$ptr_package" | grep -v -q '^phase=complete$'; then
                ptr_pkg_all_complete=0
            fi
        fi
    fi

    ptr_tree_journal_prefix=""
    ptr_tree_lane=""
    if [ -f "$ptr_tree" ]; then
        if receipt_value "$ptr_tree" "component:journal" role >/dev/null 2>&1; then
            ptr_tree_journal_prefix=$(receipt_value "$ptr_tree" "component:journal" prefix 2>/dev/null || echo "")
            ptr_tree_lane=$(receipt_value "$ptr_tree" "solstone" lane 2>/dev/null || echo "$OPT_LANE")
        elif receipt_value "$ptr_tree" "component:cli" role >/dev/null 2>&1; then
            ptr_tree_journal_prefix=$(receipt_value "$ptr_tree" "component:cli" prefix 2>/dev/null || echo "")
            ptr_tree_lane=$(receipt_value "$ptr_tree" "solstone" lane 2>/dev/null || echo "$OPT_LANE")
        fi
    fi

    ptr_pkg_journal_lane=""
    if [ -f "$ptr_package" ] && [ -s "$ptr_package" ]; then
        if receipt_value "$ptr_package" "component:journal" role >/dev/null 2>&1 || receipt_value "$ptr_package" "component:cli" role >/dev/null 2>&1; then
            ptr_pkg_journal_lane=$(receipt_value "$ptr_package" "solstone" lane 2>/dev/null || echo "$OPT_LANE")
        fi
    fi

    if [ "$ptr_pkg_all_complete" -eq 1 ] && [ -n "$ptr_tree_journal_prefix" ]; then
        remedy_bin="$(shell_quote "${ptr_tree_journal_prefix}/bin/solstone")"
        printf '%s update --lane %s\n' "$remedy_bin" "$(shell_quote "$ptr_tree_lane")" >&2
        return 0
    fi

    if [ "$ptr_pkg_all_complete" -eq 1 ] && [ -n "$ptr_pkg_journal_lane" ]; then
        printf 'solstone update --lane %s\n' "$(shell_quote "$ptr_pkg_journal_lane")" >&2
        return 0
    fi

    ptr_lane="$OPT_LANE"
    ptr_prefix=""
    ptr_no_start=0
    ptr_no_path=0
    if [ -f "$ptr_tree" ] && receipt_value "$ptr_tree" "component:tmux" role >/dev/null 2>&1; then
        ptr_lane=$(receipt_value "$ptr_tree" "solstone" lane 2>/dev/null || echo "$OPT_LANE")
        ptr_prefix=$(receipt_value "$ptr_tree" "component:tmux" prefix 2>/dev/null || echo "")
        [ "$(receipt_value "$ptr_tree" "component:tmux" no_start 2>/dev/null)" = "1" ] && ptr_no_start=1
        [ "$(receipt_value "$ptr_tree" "component:tmux" no_path 2>/dev/null)" = "1" ] && ptr_no_path=1
    elif [ -f "$ptr_package" ] && [ -s "$ptr_package" ] && receipt_value "$ptr_package" "component:tmux" role >/dev/null 2>&1; then
        ptr_lane=$(receipt_value "$ptr_package" "solstone" lane 2>/dev/null || echo "$OPT_LANE")
        pol=$(receipt_value "$ptr_package" "component:tmux" service_policy 2>/dev/null || echo "")
        [ "$pol" = "skip-service" ] && ptr_no_start=1
    fi

    direct_line="curl -fsSL https://solstone.app/install.sh | sh -s -- --upgrade --components tmux --lane $(shell_quote "$ptr_lane")"
    if [ -n "$ptr_prefix" ]; then
        direct_line="${direct_line} --prefix $(shell_quote "$ptr_prefix")"
    fi
    if [ "$ptr_no_start" -eq 1 ]; then
        direct_line="${direct_line} --no-start"
    fi
    if [ "$ptr_no_path" -eq 1 ]; then
        direct_line="${direct_line} --no-path"
    fi

    printf '%s\n' "$direct_line" >&2
}

interrupted_message() {
    if [ "$NATIVE_ATTEMPTED" -eq 1 ]; then
        printf '%s' "$(solstone_msg 178)"
    else
        printf '%s' "$(solstone_msg 177)"
    fi
}

installer_owns_journal_handoff() {
    [ "$OPT_UPGRADE" -eq 0 ] && [ "$OPT_NO_START" -eq 0 ] && [ "$STANDALONE_MOVE" -eq 0 ] \
        && [ -z "$ADOPT_PACKAGE_COMPONENTS" ]
}

journal_opens_with_link() {
    case "${1%%-*}" in
        ''|0.*|1.*|2.0.[0-9]|2.0.[1-5][0-9]|2.0.6[0-7]) return 1 ;;
        *) return 0 ;;
    esac
}

finish_journal_install() {
    [ "$HOST_OS" = linux ] && [ "${JOURNAL_REVERIFIED:-0}" -eq 0 ] && installer_owns_journal_handoff || return 0
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in *" journal "*) ;; *) return 0 ;; esac
    fj_bin="${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin"
    fj_cmd="solstone journal"
    case " $PACKAGE_SELECTED_COMPONENTS " in
        *" journal "*)
            fj_bin=/usr/bin
            if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then
                fj_bin="${SOLSTONE_FAKE_ROOT}/usr/bin"
            fi
            ;;
        *)
            [ "$OPT_NO_PATH" -eq 0 ] || fj_cmd="$(shell_quote "$fj_bin/solstone") journal"
            ;;
    esac
    fj_version=$(cat "${SCRATCH_DIR}/manifest/components/journal/version")
    fj_url=
    fj_port=
    if fj_status=$(run_installed_journal "$fj_bin" "$fj_version" settings convey status --json); then
        fj_url=$(printf '%s\n' "$fj_status" | sed -n 's/^[[:space:]]*"dashboard_url"[[:space:]]*:[[:space:]]*"\(http:\/\/localhost:[0-9][0-9]*\)"[[:space:]]*$/\1/p')
        fj_port=${fj_url##*:}
        case "$fj_port" in ''|*[!0-9]*|??????*) fj_port= ;; esac
        if [ -n "$fj_port" ] && { [ "$fj_port" -lt 1 ] || [ "$fj_port" -gt 65535 ]; }; then
            fj_port=
        fi
    fi
    if journal_opens_with_link "$fj_version"; then
        if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
            if run_installed_journal "$fj_bin" "$fj_version" open /init </dev/null >/dev/null 2>&1; then
                log_info "$(solstone_msg 158 "$fj_cmd" "open /init")"
            else
                log_info "$(solstone_msg 156 "$fj_cmd" "open /init")"
                log_info "$(solstone_msg 375)"
            fi
            log_info "$(solstone_msg 18 "$fj_cmd" "open /app/network/")"
        else
            log_info "$(solstone_msg 156 "$fj_cmd" "open /init")"
            if [ -n "$fj_port" ]; then
                log_info "$(solstone_msg 159 "SSH")"
                log_info "  ssh -N -L ${fj_port}:127.0.0.1:${fj_port} -L 7659:127.0.0.1:7659 YOUR_LOGIN@JOURNAL_COMPUTER"
                log_info "$(solstone_msg 335 "YOUR_LOGIN" "JOURNAL_COMPUTER" "SSH")"
                log_info "$(solstone_msg 415 "$fj_cmd" "open /init --print-url")"
            fi
            log_info "$(solstone_msg 19 "$fj_cmd" "open /app/network/ --print-url")"
        fi
    else
        if [ -z "$fj_port" ]; then
            log_info "$(solstone_msg 449 "/init" "http://localhost:5015/init")"
            return 0
        fi
        log_info "$(solstone_msg 157 "$fj_url" "/init")"
        if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
            if ! xdg-open "$fj_url/init" </dev/null >/dev/null 2>&1; then
                log_info "$(solstone_msg 374)"
            fi
        else
            log_info "$(solstone_msg 159 "SSH")"
            log_info "  ssh -N -L ${fj_port}:127.0.0.1:${fj_port} -L 7659:127.0.0.1:7659 YOUR_LOGIN@JOURNAL_COMPUTER"
            log_info "$(solstone_msg 336 "YOUR_LOGIN" "JOURNAL_COMPUTER" "SSH" "$fj_url" "/init")"
        fi
        log_info "$(solstone_msg 17 "$fj_url" "/app/network/")"
    fi
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
        *" desktop "*)
            [ "${HEADLESS_FRESH_MOVE:-0}" -eq 1 ] || log_info "$(solstone_msg 297)"
            ;;
        *)
            if [ "${HEADLESS_FRESH_MOVE:-0}" -eq 0 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && [ -d "${SCRATCH_DIR}/manifest/components/desktop/arches/${HOST_ARCH}" ]; then
                log_info "$(solstone_msg 448)"
                log_info "  curl -fsSL https://solstone.app/install.sh | sh -s -- --components desktop"
                log_info "$(solstone_msg 414)"
            fi
            ;;
    esac
}

is_app_version_dir_name() {
    avn_name="$1"
    avn_digest=${avn_name##*-}
    avn_version=${avn_name%-*}
    [ "${#avn_digest}" -eq 12 ] || return 1
    case "$avn_digest" in *[!0123456789abcdef]*) return 1 ;; esac
    is_canonical_version "$avn_version"
}

app_version_dir_in_use() {
    avu_dir="$1"
    avu_real=$(cd "$avu_dir" 2>/dev/null && pwd -P) || return 0
    for avu_file in "${HOME}/.config/systemd/user/$2.service" \
        "${HOME}"/.config/*/NativeMessagingHosts/*.json \
        "${HOME}"/.config/BraveSoftware/Brave-Browser/NativeMessagingHosts/*.json \
        "${HOME}"/.mozilla/native-messaging-hosts/*.json; do
        [ -f "$avu_file" ] || continue
        grep -F -e "$avu_dir/" -e "$avu_real/" "$avu_file" >/dev/null 2>&1 && return 0
    done
    for avu_exe in /proc/[0-9]*/exe; do
        avu_target=$(readlink "$avu_exe" 2>/dev/null) || continue
        case "$avu_target" in "$avu_real"/*) return 0 ;; esac
    done
    return 1
}

prune_app_versions() {
    pav_root="${OPT_PREFIX}/opt/solstone/$1"
    case "$1" in desktop) pav_unit=solstone-linux ;; *) pav_unit=solstone-tmux ;; esac
    pav_current=$(readlink "${pav_root}/current" 2>/dev/null) || return 0
    pav_kept=1
    pav_oldifs=$IFS
    IFS='
'
    for pav_dir in $(ls -1dt -- "$pav_root"/* 2>/dev/null); do
        pav_name=${pav_dir##*/}
        if [ ! -d "$pav_dir" ] || [ -L "$pav_dir" ]; then continue; fi
        [ "$pav_name" != "$pav_current" ] || continue
        is_app_version_dir_name "$pav_name" || continue
        if [ "$pav_kept" -lt 3 ]; then
            pav_kept=$((pav_kept + 1))
            continue
        fi
        app_version_dir_in_use "$pav_dir" "$pav_unit" && continue
        if rm -rf -- "$pav_dir" 2>/dev/null && [ "$1" = desktop ]; then
            rm -f -- "$pav_root/.$pav_name.windows" 2>/dev/null || true
        fi
    done
    IFS=$pav_oldifs
}

prepare_desktop_updates() {
    [ "$HOST_OS" = linux ] && [ -z "$PACKAGE_SELECTED_COMPONENTS" ] && [ "$OPT_LANE" = release ] \
        && [ "$OPT_ORIGIN" = "$DEFAULT_ORIGIN" ] && [ "$(id -u)" -gt 0 ] || return 0
    pdu_receipt=$(tree_receipt_path)
    pdu_choice="${pdu_receipt%/*}/automatic-update"
    pdu_enabled=0
    if [ -f "$pdu_choice" ] && [ ! -L "$pdu_choice" ] && [ "$(cat "$pdu_choice")" = on ]; then
        pdu_enabled=1
    fi
    if [ "$TREE_SELECTED_COMPONENTS" = desktop ] && [ ! -e "$pdu_receipt" ] && [ ! -L "$pdu_receipt" ] \
        && [ "$STANDALONE_MOVE" -eq 0 ] && [ "$OPT_UPGRADE" -eq 0 ] && [ "$OPT_UNINSTALL" -eq 0 ] \
        && [ "$OPT_NO_AUTO_UPDATE" -eq 0 ] && [ "$(component_no_start desktop)" -eq 0 ] \
        && [ ! -e "$OPT_PREFIX/bin/solstone-linux" ] && [ ! -L "$OPT_PREFIX/bin/solstone-linux" ] \
        && [ ! -e "$OPT_PREFIX/opt/solstone/desktop" ] && [ ! -L "$OPT_PREFIX/opt/solstone/desktop" ]; then
        if [ "$pdu_enabled" -eq 1 ]; then
            DESKTOP_AUTO=restore
        elif [ ! -e "$pdu_choice" ] && [ ! -L "$pdu_choice" ]; then
            DESKTOP_AUTO=fresh
        fi
        return 0
    fi
    [ -f "$pdu_receipt" ] && [ "$(receipt_value "$pdu_receipt" component:desktop status 2>/dev/null || true)" = installed ] || return 0
    pdu_revision=$(receipt_value "$pdu_receipt" component:desktop installer_revision 2>/dev/null || true)
    if ! pq_int_ge "$pdu_revision" 37; then
        if [ "$OPT_UNINSTALL" -eq 0 ]; then DESKTOP_AUTO=existing; fi
        return 0
    fi
    if [ "$OPT_UNINSTALL" -eq 1 ]; then
        for pdu_native in journal cli; do
            case " $TREE_SELECTED_COMPONENTS " in
                *" $pdu_native "*) ;;
                *) continue ;;
            esac
            [ "$(receipt_value "$pdu_receipt" "component:$pdu_native" status 2>/dev/null || true)" = installed ] || continue
            DESKTOP_AUTO=detach-native
            case " $TREE_SELECTED_COMPONENTS " in
                *" desktop "*) DESKTOP_AUTO=detach-both ;;
                *) if [ "$pdu_enabled" -eq 1 ]; then DESKTOP_AUTO=restore; fi ;;
            esac
            return 0
        done
        case " $TREE_SELECTED_COMPONENTS " in
            *" desktop "*) if [ "$ipm_tree_records_journal" -eq 0 ]; then DESKTOP_AUTO=detach; fi ;;
        esac
        return 0
    fi
    case " $TREE_SELECTED_COMPONENTS " in
        *" journal "*|*" cli "*)
            pdu_service="$HOME/.config/systemd/user/solstone-update.service"
            if [ "$pdu_enabled" -eq 1 ] && { service_matches desktop "$pdu_service" || service_matches journal "$pdu_service"; }; then
                DESKTOP_AUTO=transfer
            elif [ "$(receipt_value "$pdu_receipt" component:journal status 2>/dev/null || true)" != installed ] \
                && [ "$(receipt_value "$pdu_receipt" component:cli status 2>/dev/null || true)" != installed ]; then
                DESKTOP_AUTO=existing
                if [ "$pdu_enabled" -eq 1 ]; then DESKTOP_AUTO=transfer; fi
            fi
            ;;
    esac
}

timer_matches() {
    [ -f "$1" ] && [ ! -L "$1" ] && cmp -s "$1" - <<'TIMER'
[Unit]
Description=solstone daily update check

[Timer]
OnCalendar=daily
RandomizedDelaySec=4h
Persistent=true

[Install]
WantedBy=timers.target
TIMER
}

render_update_service() {
    rus_prefix=$(printf '%s' "$OPT_PREFIX" | sed 's/%/%%/g; s/\$/$$/g') || return 1
    rus_root=$(printf '%s' "${ipm_data_dir%/solstone}" | sed 's/%/%%/g') || return 1
    case "$rus_prefix$rus_root" in *'"'*|*"\\"*) return 1 ;; esac
    case "$1" in
        desktop) rus_exe="$rus_prefix/bin/solstone-linux" ;;
        journal|legacy) rus_exe="$rus_prefix/current/bin/solstone" ;;
        *) return 1 ;;
    esac
    cat <<SERVICE
[Unit]
Description=solstone automatic update

[Service]
Type=oneshot
ExecStart="$rus_exe" update --unattended
Nice=10
IOSchedulingClass=idle
TimeoutStartSec=2h
SERVICE
    if [ "$1" != legacy ]; then printf 'Environment="XDG_DATA_HOME=%s"\n' "$rus_root"; fi
}

service_matches() {
    [ -f "$2" ] && [ ! -L "$2" ] || return 1
    render_update_service "$1" >"$SCRATCH_DIR/update-unit" && cmp -s "$2" "$SCRATCH_DIR/update-unit"
}

transfer_desktop_timer() (
    tdt_dir="$HOME/.config/systemd/user"
    tdt_service="$tdt_dir/solstone-update.service"
    exec 9<"$tdt_dir"
    flock -n 9 || return 1
    [ "$(cat "$pdu_choice" 2>/dev/null)" = on ] || return 1
    timer_matches "$tdt_dir/solstone-update.timer" || return 1
    if ! service_matches journal "$tdt_service"; then
        service_matches desktop "$tdt_service" || return 1
        tdt_tmp=$(mktemp "$tdt_service.XXXXXX") || return 1
        if ! render_update_service journal >"$tdt_tmp" || ! mv -Tf "$tdt_tmp" "$tdt_service"; then
            rm -f "$tdt_tmp"
            return 1
        fi
    fi
    systemctl --user daemon-reload >/dev/null 2>&1 &&
        systemctl --user enable --now solstone-update.timer >/dev/null 2>&1 &&
        systemctl --user is-enabled --quiet solstone-update.timer &&
        systemctl --user is-active --quiet solstone-update.timer
)

detach_update_timer() (
    dut_dir="$HOME/.config/systemd/user"
    dut_timer="$dut_dir/solstone-update.timer"
    dut_service="$dut_dir/solstone-update.service"
    [ -d "$dut_dir" ] || return 0
    exec 9<"$dut_dir"
    flock -n 9 || return 1
    [ ! -L "$dut_timer" ] && [ ! -L "$dut_service" ] || return 1
    if [ ! -e "$dut_timer" ] && [ ! -e "$dut_service" ]; then return 0; fi
    if ! service_matches desktop "$dut_service"; then
        [ "$1" = journal ] || return 1
        service_matches journal "$dut_service" || service_matches legacy "$dut_service" || return 1
    fi
    if [ -e "$dut_timer" ]; then
        timer_matches "$dut_timer" && systemctl --user disable --now solstone-update.timer >/dev/null 2>&1 || return 1
    fi
    rm -f "$dut_timer" "$dut_service" && systemctl --user daemon-reload >/dev/null 2>&1
)

enable_desktop_updates() {
    eau_app="$OPT_PREFIX/bin/solstone-linux"
    eau_cmd=solstone-linux
    [ "$OPT_NO_PATH" -eq 0 ] || eau_cmd=$(shell_quote "$eau_app")
    PQ_DESKTOP_PENDING=""
    if eau_verified=$(installed_desktop_verifier); then
        eau_status=0
        eau_reply=$("$eau_verified" update --automatic on "--$DESKTOP_AUTO" </dev/null 2>/dev/null) || eau_status=$?
        case "$eau_status:$DESKTOP_AUTO:$eau_reply" in
            2:fresh:) return 0 ;;
            '0:fresh:{"status":"on","success":true}')
                add_notice "$(solstone_msg 125 "$eau_cmd update --automatic off")"
                return 0 ;;
            '0:restore:{"status":"on","success":true}'|'0:restore:{"status":"paused","success":true}') return 0 ;;
        esac
    fi
    add_notice "$(solstone_msg 124 "$eau_cmd update --automatic on")"
}

enable_automatic_updates() {
    case "$DESKTOP_AUTO" in
        fresh|restore) enable_desktop_updates; return 0 ;;
        existing) return 0 ;;
        transfer)
            if ! transfer_desktop_timer; then
                add_notice "$(solstone_msg 141)"
            fi
            return 0
            ;;
    esac
    [ "$HOST_OS" = linux ] && [ "$AUTO_UPDATE_FRESH" -eq 1 ] && [ "$OPT_NO_AUTO_UPDATE" -eq 0 ] \
        && [ "$(component_no_start journal)" -eq 0 ] && [ "$OPT_UPGRADE" -eq 0 ] || return 0
    case " $SUCCEEDED_COMPONENTS " in *" journal "*) ;; *) return 0 ;; esac
    eau_bin="${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin/solstone"
    "$eau_bin" update --automatic on </dev/null >/dev/null 2>&1 || return 0
    eau_off="solstone update --automatic off"
    [ "$OPT_NO_PATH" -eq 0 ] || eau_off="$(shell_quote "$eau_bin") update --automatic off"
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
        *" desktop "*)
            add_notice "$(solstone_msg 487 "$eau_off")"
            ;;
        *)
            add_notice "$(solstone_msg 489 "$eau_off")"
            ;;
    esac
}

point_package_route_at_repository() {
    [ "$HOST_OS" = linux ] && [ -n "$PACKAGE_SELECTED_COMPONENTS" ] || return 0
    ppr_etc=/etc
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_ETC_ROOT:-}" ]; then ppr_etc="$SOLSTONE_ETC_ROOT"; fi
    grep -rqsF 'updates.solstone.app/linux/' "$ppr_etc/apt/sources.list" "$ppr_etc/apt/sources.list.d" \
        "$ppr_etc/yum.repos.d" "$ppr_etc/zypp/repos.d" && return 0
    log_info "$(solstone_msg 450 "solstone.app/install#linux-packages")"
}

finish_desktop_install() {
    [ "$HOST_OS" = linux ] || return 0
    if [ "$OPT_UPGRADE" -eq 1 ]; then
        [ "${TMUX_MOVE_FRESH_DESKTOP:-0}" -eq 1 ] || return 0
    fi
    [ "${HEADLESS_FRESH_MOVE:-0}" -eq 0 ] || return 0
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
        *" journal "*) return 0 ;;
        *" desktop "*) ;;
        *) return 0 ;;
    esac
    log_info "$(solstone_msg 284)"
}

desktop_windows_hint() {
    [ "$HOST_OS" = linux ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || return 0
    dwh_app="${MOVE_DESKTOP_BIN:-}"
    if [ -z "$dwh_app" ]; then
        case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
            *" desktop "*) ;;
            *) return 0 ;;
        esac
        dwh_app="${OPT_PREFIX}/bin/solstone-linux"
        case " $PACKAGE_SELECTED_COMPONENTS " in
            *" desktop "*)
                dwh_app=/usr/bin/solstone-linux
                if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then
                    dwh_app="${SOLSTONE_FAKE_ROOT}/usr/bin/solstone-linux"
                fi
                ;;
        esac
    fi
    [ -x "$dwh_app" ] || return 0
    dwh_said=$("$dwh_app" doctor --windows 2>/dev/null </dev/null) || return 0
    [ -z "$dwh_said" ] || log_info "
$dwh_said"
}

report_exit() {
    status="$1"
    code="$2"
    message="$3"
    if [ "$status" != success ] && [ "$TREE_TXN_ACTIVE" -eq 1 ]; then
        TREE_TXN_ACTIVE=0
        if rollback_tree_handlers; then
            if [ -n "$TREE_CREATED_ROOT" ]; then
                rm -rf -- "$TREE_CREATED_ROOT" || { code=rollback-failed; message="$(solstone_msg 87 "$message" "$TREE_CREATED_ROOT")"; }
            fi
        else
            code=rollback-failed
            message="$(solstone_msg 332 "$message")"
        fi
    fi
    [ "$MOVE_DESKTOP_STEP" -eq 0 ] || move_restore_options
    if [ "$status" != success ] && [ "$MOVE_RECEIPT_ACTIVE" -eq 1 ]; then
        MOVE_RECEIPT_ACTIVE=0
        mr_receipt=$(tree_receipt_path)
        if [ -n "$MOVE_RECEIPT_SNAPSHOT" ]; then
            mr_restored=0
            cp -p "$MOVE_RECEIPT_SNAPSHOT" "${mr_receipt}.restore.$$" 2>/dev/null \
                && mv -Tf "${mr_receipt}.restore.$$" "$mr_receipt" 2>/dev/null && mr_restored=1
        else
            mr_restored=0
            rm -f "$mr_receipt" 2>/dev/null && mr_restored=1
        fi
        if [ "$mr_restored" -eq 0 ]; then
            code=rollback-failed
            message="$(solstone_msg 417 "$message" "$mr_receipt")"
        elif [ "$NATIVE_COMMITTED" -eq 1 ]; then
            message="$(solstone_msg 490 "$message" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "install.sh")"
        else
            mr_lead="$(solstone_msg 293)"
            [ "$code" != interrupted ] || mr_lead="$(solstone_msg 339)"
            message="$(solstone_msg 419 "$message" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "$mr_lead" "install.sh")"
        fi
        NATIVE_ATTEMPTED=0
    fi
    if [ "$status" != success ] && [ "$NATIVE_ATTEMPTED" -eq 1 ]; then
        rx_then="$(solstone_msg 294)"
        [ "$code" != interrupted ] || rx_then="$(solstone_msg 340)"
        if [ "$NATIVE_COMMITTED" -eq 1 ]; then
            message="$(solstone_msg 391 "$message" "install.sh")"
        elif ! journal_tree_shape_present; then
            message="$(solstone_msg 394 "$message" "$rx_then" "install.sh")"
        else
            if [ "$code" = interrupted ]; then rx_lead="$(solstone_msg 339)"; else rx_lead="$(solstone_msg 293)"; fi
            message="$(solstone_msg 289 "$message" "$rx_lead" "install.sh")"
        fi
    fi
    operation=install
    [ "$OPT_UPGRADE" -eq 0 ] || operation=upgrade
    [ "$OPT_UNINSTALL" -eq 0 ] || operation=uninstall
    [ "$OPT_LIST" -eq 0 ] || operation=list
    if [ "$OPT_JSON" -eq 1 ]; then
        comp_json=""
        report_components="${REPORT_COMPONENTS:-$SELECTED_COMPONENTS}"
        if [ -n "$report_components" ]; then
            first_c=1
            for comp in $report_components; do
                c_role="$comp"
                c_status="succeeded"
                c_phase="complete"
                c_unchanged=0
                c_succeeded=0
                case " $UNCHANGED_COMPONENTS " in
                    *" $comp "*) c_status="unchanged"; c_unchanged=1 ;;
                esac
                case " $SUCCEEDED_COMPONENTS " in
                    *" $comp "*) c_succeeded=1 ;;
                esac
                if [ "$status" != "success" ] && [ "$c_unchanged" -eq 0 ] && [ "$c_succeeded" -eq 0 ]; then
                    c_status="failed"
                    c_phase="failed"
                    if [ -n "$ATTEMPTED_COMPONENTS" ]; then
                        case " $ATTEMPTED_COMPONENTS " in
                            *" $comp "*) ;;
                            *) c_status="unattempted"; c_phase="unattempted" ;;
                        esac
                    fi
                fi
                if [ "$status" = "success" ] && [ "$OPT_DRY_RUN" -eq 1 ]; then
                    c_status="planned"
                    c_phase="planned"
                fi
                c_route="$OPT_ROUTE"
                case " $TREE_SELECTED_COMPONENTS " in *" $comp "*) c_route="tree" ;; esac
                case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) c_route="$PKG_VARIANT" ;; esac
                case "$comp" in
                    desktop) [ -z "$MOVE_DESKTOP_ROUTE" ] || c_route="$MOVE_DESKTOP_ROUTE" ;;
                    tmux) [ -z "$TMUX_OLD_ROUTE" ] || c_route="$TMUX_OLD_ROUTE" ;;
                esac
                case " $REMOVED_COMPONENTS " in
                    *" $comp "*) c_status="removed"; c_phase="removed" ;;
                esac
                c_version_json=null
                if [ "$OPT_UNINSTALL" -eq 0 ] && [ -n "$SCRATCH_DIR" ]; then
                    c_key="$comp"
                    [ "$comp" != cli ] || c_key=journal
                    c_version_file="${SCRATCH_DIR}/manifest/components/${c_key}/version"
                    [ ! -f "$c_version_file" ] || c_version_json=$(json_string "$(cat "$c_version_file")")
                fi
                if [ "$comp" = "tmux" ] && [ -n "$TMUX_MOVE_REASON" ]; then
                    c_status="$TMUX_MOVE_STATUS"
                    c_block="\"$comp\":{\"role\":\"$c_role\",\"status\":\"$c_status\",\"reason\":\"$TMUX_MOVE_REASON\",\"route\":\"$c_route\",\"phase\":\"$c_phase\",\"target_version\":$c_version_json}"
                else
                    c_block="\"$comp\":{\"role\":\"$c_role\",\"status\":\"$c_status\",\"route\":\"$c_route\",\"phase\":\"$c_phase\",\"target_version\":$c_version_json}"
                fi
                if [ $first_c -eq 1 ]; then
                    comp_json="$c_block"
                    first_c=0
                else
                    comp_json="${comp_json},${c_block}"
                fi
            done
        fi

        lock_st="unlocked"
        snap_st="unlocked"
        receipts_json="[]"
        if [ "$OPT_DRY_RUN" -eq 0 ]; then
            if [ "$status" = "success" ]; then lock_st="released"; snap_st="converged"; fi
            r_tree=$(tree_receipt_path)
            r_package=$(package_receipt_path)
            case "$OPT_ROUTE" in
                tree) [ ! -e "$r_tree" ] || receipts_json="[$(json_string "$r_tree")]" ;;
                mixed)
                    if [ -e "$r_tree" ] && [ -e "$r_package" ]; then
                        receipts_json="[$(json_string "$r_tree"),$(json_string "$r_package")]"
                    elif [ -e "$r_tree" ]; then
                        receipts_json="[$(json_string "$r_tree")]"
                    elif [ -e "$r_package" ]; then
                        receipts_json="[$(json_string "$r_package")]"
                    fi
                    ;;
                *) [ ! -e "$r_package" ] || receipts_json="[$(json_string "$r_package")]" ;;
            esac
        fi

        v_layer="${VERIFICATION_LAYERS:-not-completed}"
        m_state=$(current_mutation_state)

        status_json="$status"
        [ "$status" != "success" ] && status_json="refusal"

        printf '{"status":%s,"operation":%s,"prefix":%s,"root_code":%s,"message":%s,"lane":%s,"platform_version":%s,"arch":%s,"route":%s,"lock_state":%s,"snapshot_consistency":%s,"receipt_paths":%s,"notices":%s,"verification_layers":%s,"mutation_state":%s,"components":{%s}}\n' \
            "$(json_string "$status_json")" "$(json_string "$operation")" "$(json_string "$OPT_PREFIX")" "$(json_string "$code")" "$(json_string "$message")" "$(json_string "$OPT_LANE")" "$(json_string "${RESOLVED_VERSION:-$OPT_VERSION}")" "$(json_string "$HOST_ARCH")" "$(json_string "$OPT_ROUTE")" "$(json_string "$lock_st")" "$(json_string "$snap_st")" "$receipts_json" "${OPT_NOTICES_JSON}" "$(json_string "$v_layer")" "$(json_string "$m_state")" "$comp_json"
    else
        if [ "$status" = "success" ] && [ "$OPT_DRY_RUN" -eq 1 ]; then
            log_info "$(solstone_msg 327)"
        elif [ "$status" = "success" ]; then
            case "$operation" in
                upgrade) log_info "$(solstone_msg 477)" ;;
                uninstall) log_info "$(solstone_msg 466)" ;;
                *) log_info "$(solstone_msg 168)" ;;
            esac
            if [ "$OPT_UNINSTALL" -eq 0 ]; then
                for comp in ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS}; do
                    c_key="$comp"
                    [ "$comp" != cli ] || c_key=journal
                    c_version=$(cat "${SCRATCH_DIR}/manifest/components/${c_key}/version" 2>/dev/null || true)
                    c_route="$OPT_ROUTE"
                    case " $TREE_SELECTED_COMPONENTS " in *" $comp "*) c_route="tree" ;; esac
                    case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) c_route="$PKG_VARIANT" ;; esac
                    case "$comp" in
                        desktop) [ -z "$MOVE_DESKTOP_ROUTE" ] || c_route="$MOVE_DESKTOP_ROUTE" ;;
                        tmux) [ -z "$TMUX_OLD_ROUTE" ] || c_route="$TMUX_OLD_ROUTE" ;;
                    esac
                    log_info "  $comp $c_version ($c_route)"
                done
                case "$TMUX_MOVE_REASON" in
                    declined|removal-failed|retry|failed)
                        [ -z "$MOVE_ROOT_MESSAGE" ] || log_info "$MOVE_ROOT_MESSAGE"
                        ;;
                esac
                case "$OPT_ROUTE" in tree|mixed) log_info "$(solstone_msg 169 "$OPT_PREFIX")" ;; esac
                if [ "$OPT_NO_START" -eq 1 ]; then
                    log_info "$(solstone_msg 355 "--no-start")"
                elif [ -n "$OPT_NO_START_COMPONENTS" ]; then
                    log_info "$(solstone_msg 355 "--no-start-components $OPT_NO_START_COMPONENTS")"
                fi
                if [ "$OPT_NO_PATH" -eq 0 ] && [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env" ]; then
                    env_command=". \"${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env\""
                    log_info "$(solstone_msg 480 "$env_command")"
                fi
                finish_journal_install
                finish_desktop_install
                desktop_windows_hint
                point_package_route_at_repository
            fi
        else
            log_err "$code: $message"
        fi
    fi

    if [ -n "$TMUX_MOVE_REASON" ] && [ "$TMUX_MOVE_NO_REMEDY" -eq 0 ]; then
        case "$TMUX_MOVE_STATUS" in
            kept|failed)
                print_tmux_remedy
                ;;
        esac
    fi

    if [ -n "$TMUX_MARKER_FILE" ]; then
        if [ "$MOVE_PACKAGE_DECLINED" -eq 1 ] \
            || { [ "$status" != "success" ] && [ "$MOVE_DESKTOP_WRITTEN" -eq 0 ]; }; then
            rm -f "$TMUX_MARKER_FILE" 2>/dev/null || true
        fi
    fi

    cleanup_scratch
    if [ "$status" = "success" ]; then
        exit 0
    else
        exit 1
    fi
}

detect_host() {
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_HOST_OS:-}" ]; then
        u_os="$SOLSTONE_TEST_HOST_OS"
    else
        u_os=$(uname -s 2>/dev/null || echo "unknown")
    fi
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_HOST_ARCH:-}" ]; then
        u_arch="$SOLSTONE_TEST_HOST_ARCH"
    else
        u_arch=$(uname -m 2>/dev/null || echo "unknown")
    fi
    case "$u_os" in
        Linux) HOST_OS="linux" ;;
        Darwin) HOST_OS="darwin" ;;
        *) report_exit "refusal" "unsupported-platform" "$(solstone_msg 296 "$u_os")" ;;
    esac
    case "$u_arch" in
        x86_64|amd64)
            HOST_ARCH="x86_64"
            ;;
        aarch64|arm64)
            HOST_ARCH="aarch64"
            ;;
        *)
            report_exit "refusal" "unsupported-arch" "$(solstone_msg 26 "$u_arch")"
            ;;
    esac
    if [ "$HOST_OS" = "darwin" ] && [ "$HOST_ARCH" != "aarch64" ]; then
        report_exit "refusal" "unsupported-arch" "$(solstone_msg 367)"
    fi
}

os_release_path() {
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_OS_RELEASE:-}" ]; then
        printf '%s\n' "$SOLSTONE_TEST_OS_RELEASE"
    else
        printf '%s\n' /etc/os-release
    fi
}

refuse_missing_prerequisite() {
    rmp_code="$1"
    rmp_grammar="$2"
    rmp_missing="$3"
    rmp_package="$4"
    rmp_purpose="$5"
    case "$rmp_grammar" in
        neither) rmp_found="$(solstone_msg 483)" ;;
        *) rmp_found="$(solstone_msg 484)" ;;
    esac
    report_exit "refusal" "$rmp_code" "$(solstone_msg 23 "$rmp_missing" "$rmp_found" "$rmp_purpose" "$(install_hint "$rmp_package" "$(os_release_path)")")"
}

detect_curl_retry_all_errors() {
    [ "$CURL_RETRY_ALL_ERRORS_CHECKED" -eq 1 ] && return 0
    CURL_RETRY_ALL_ERRORS_CHECKED=1
    CURL_RETRY_ALL_ERRORS=""
    case "$(curl -q --help all 2>/dev/null || curl -q --help 2>/dev/null)" in
        *--retry-all-errors*) CURL_RETRY_ALL_ERRORS="--retry-all-errors" ;;
    esac
}

detect_fetch_tool() {
    if command -v curl >/dev/null 2>&1; then
        FETCH_TOOL="curl"
    elif command -v wget >/dev/null 2>&1; then
        FETCH_TOOL="wget"
    else
        _sol_neither="$(solstone_msg 283)"
        refuse_missing_prerequisite "missing-fetch-tool" neither "$(solstone_msg 288 "$_sol_neither" "curl" "wget")" curl "$(solstone_msg 295)"
    fi
}

preflight_linux_prerequisites() {
    detect_fetch_tool
    plp_tools="awk"
    if [ "$OPT_LIST" -eq 0 ] || ! command -v minisign >/dev/null 2>&1; then
        plp_tools="$plp_tools sha256sum"
    fi
    if [ "$OPT_DRY_RUN" -eq 0 ] && [ "$OPT_LIST" -eq 0 ] && [ "$OPT_UNINSTALL" -eq 0 ]; then
        plp_tools="$plp_tools tar"
    fi
    for plp_tool in $plp_tools; do
        command -v "$plp_tool" >/dev/null 2>&1 && continue
        case "$plp_tool" in
            awk) plp_package=gawk; plp_purpose="$(solstone_msg 202)" ;;
            sha256sum) plp_package=coreutils; plp_purpose="$(solstone_msg 202)" ;;
            *) plp_package="$plp_tool"; plp_purpose="$(solstone_msg 203)" ;;
        esac
        refuse_missing_prerequisite "missing-tool" one "$plp_tool" "$plp_package" "$plp_purpose"
    done
    if [ "$OPT_DRY_RUN" -eq 0 ] && [ "$OPT_LIST" -eq 0 ] && ! command -v flock >/dev/null 2>&1; then
        refuse_missing_prerequisite "lock-tool-missing" one flock util-linux "$(solstone_msg 201)"
    fi
}

macos_report_exit() {
    mac_status="$1"
    mac_code="$2"
    mac_message="$3"
    mac_components=""
    mac_first=1
    for mac_component in ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS}; do
        mac_component_status="failed"
        case " $UNCHANGED_COMPONENTS " in *" $mac_component "*) mac_component_status="unchanged" ;; esac
        case " $SUCCEEDED_COMPONENTS " in *" $mac_component "*) mac_component_status="installed" ;; esac
        if [ "$mac_status" = "success" ] && [ "$OPT_DRY_RUN" -eq 1 ]; then
            mac_component_status="planned"
        elif [ "$mac_status" = "success" ] && [ "$mac_code" = "list" ]; then
            mac_component_status="listed"
        fi
        mac_block="\"$mac_component\":{\"role\":\"$mac_component\",\"status\":\"$mac_component_status\",\"route\":\"app\",\"phase\":\"$mac_component_status\",\"target_version\":null}"
        if [ "$mac_first" -eq 1 ]; then
            mac_components="$mac_block"
            mac_first=0
        else
            mac_components="${mac_components},${mac_block}"
        fi
    done
    mac_layers="not-completed"
    if [ "$mac_status" = "success" ] && [ "$OPT_LIST" -eq 0 ]; then
        mac_layers="developer-id+notarization"
    fi
    if [ "$OPT_JSON" -eq 1 ]; then
        printf '{"status":%s,"root_code":%s,"message":%s,"platform":"macos","arch":%s,"verification_layers":%s,"components":{%s}}\n' \
            "$(json_string "$mac_status")" "$(json_string "$mac_code")" "$(json_string "$mac_message")" \
            "$(json_string "$HOST_ARCH")" "$(json_string "$mac_layers")" "$mac_components"
    elif [ "$mac_status" = "success" ]; then
        log_info "$mac_message"
    else
        log_err "$mac_code: $mac_message"
    fi
    [ "$mac_status" = "success" ] && exit 0
    exit 1
}

macos_refuse() {
    macos_report_exit refusal "$1" "$2"
}

macos_select_tools() {
    MACOS_CODESIGN="/usr/bin/codesign"
    MACOS_SPCTL="/usr/sbin/spctl"
    MACOS_HDIUTIL="/usr/bin/hdiutil"
    MACOS_DITTO="/usr/bin/ditto"
    MACOS_SW_VERS="/usr/bin/sw_vers"
    MACOS_APPLICATIONS="/Applications"
    MACOS_DOWNLOAD_ORIGIN="https://solstone.app"
    if [ "$TEST_SEAM" -eq 1 ]; then
        MACOS_CODESIGN="${SOLSTONE_TEST_CODESIGN:-$MACOS_CODESIGN}"
        MACOS_SPCTL="${SOLSTONE_TEST_SPCTL:-$MACOS_SPCTL}"
        MACOS_HDIUTIL="${SOLSTONE_TEST_HDIUTIL:-$MACOS_HDIUTIL}"
        MACOS_DITTO="${SOLSTONE_TEST_DITTO:-$MACOS_DITTO}"
        MACOS_SW_VERS="${SOLSTONE_TEST_SW_VERS:-$MACOS_SW_VERS}"
        MACOS_APPLICATIONS="${SOLSTONE_TEST_APPLICATIONS:-$MACOS_APPLICATIONS}"
        MACOS_DOWNLOAD_ORIGIN="${SOLSTONE_TEST_MACOS_ORIGIN:-$MACOS_DOWNLOAD_ORIGIN}"
    fi
}

macos_check_version() {
    mac_version=$("$MACOS_SW_VERS" -productVersion 2>/dev/null) \
        || macos_refuse unsupported-platform "$(solstone_msg 257)"
    mac_major=${mac_version%%.*}
    case "$mac_major" in ""|*[!0-9]*) macos_refuse unsupported-platform "$(solstone_msg 258 "$mac_version")" ;; esac
    [ "$mac_major" -ge 15 ] \
        || macos_refuse unsupported-platform "$(solstone_msg 369)"
}

macos_component_identity() {
    case "$1" in
        journal)
            MAC_COMPONENT_NAME="journal.app"
            MAC_COMPONENT_ID="app.solstone.journal"
            MAC_COMPONENT_ROUTE="journal"
            MAC_COMPONENT_CHANNEL="journal-macos"
            ;;
        app)
            MAC_COMPONENT_NAME="solstone.app"
            MAC_COMPONENT_ID="app.solstone.observer"
            MAC_COMPONENT_ROUTE="macos"
            MAC_COMPONENT_CHANNEL="solstone-macos"
            ;;
        *) macos_refuse unknown-component "$(solstone_msg 472 "$1")" ;;
    esac
    MAC_COMPONENT_TEAM="7QCG8V4M6H"
}

macos_refuse_app() {
    if [ "$mva_context" = installed ]; then
        macos_refuse "$1" "$3"
    fi
    macos_refuse "$1" "$2"
}

macos_verify_app() {
    mva_path="$1"
    mva_id="$2"
    mva_context="${3:-downloaded}"
    if [ ! -d "$mva_path" ] || [ -L "$mva_path" ]; then
        macos_refuse app-invalid "$(solstone_msg 152 "$mva_path")"
    fi
    if [ "$mva_context" = installed ]; then
        "$MACOS_CODESIGN" --verify --deep --verbose=2 "$mva_path" >/dev/null 2>&1 \
            || macos_refuse signature-invalid "$(solstone_msg 383 "$MAC_COMPONENT_NAME")"
    else
        "$MACOS_CODESIGN" --verify --strict --deep --verbose=2 "$mva_path" >/dev/null 2>&1 \
            || macos_refuse signature-invalid "$(solstone_msg 377 "$MAC_COMPONENT_NAME")"
    fi
    mva_details="${SCRATCH_DIR}/codesign-details.$$"
    "$MACOS_CODESIGN" -dvvv "$mva_path" >"$mva_details" 2>&1 \
        || macos_refuse_app signature-invalid \
            "$(solstone_msg 380 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 386 "$MAC_COMPONENT_NAME")"
    grep -Fqx "Identifier=$mva_id" "$mva_details" \
        || macos_refuse_app identity-mismatch \
            "$(solstone_msg 378 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 384 "$MAC_COMPONENT_NAME")"
    grep -Fqx "TeamIdentifier=$MAC_COMPONENT_TEAM" "$mva_details" \
        || macos_refuse_app identity-mismatch \
            "$(solstone_msg 379 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 385 "$MAC_COMPONENT_NAME")"
    "$MACOS_SPCTL" --assess --type execute --verbose=2 "$mva_path" >/dev/null 2>&1 \
        || macos_refuse_app notarization-invalid \
            "$(solstone_msg 254 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 256 "$MAC_COMPONENT_NAME")"
}

macos_fetch_dmg() {
    mfd_route="$1"
    mfd_channel="$2"
    mfd_dest="$3"
    mfd_url="${MACOS_DOWNLOAD_ORIGIN}/download/${mfd_route}/latest"
    mfd_headers="${SCRATCH_DIR}/macos-headers.$$"
    log_info "$(solstone_msg 146 "$MAC_COMPONENT_NAME")"
    command -v curl >/dev/null 2>&1 \
        || macos_refuse missing-fetch-tool "$(solstone_msg 118 "curl")"
    detect_curl_retry_all_errors
    mfd_code=$(curl -q -s -S --connect-timeout 10 --max-time 120 --retry 0 --max-redirs 0 \
        -w "%{http_code}" -D "$mfd_headers" -o /dev/null "$mfd_url") || mfd_code="000"
    if [ "$mfd_code" = "000" ]; then
        macos_refuse fetch-failed "$(solstone_msg 52 "$mfd_url")"
    elif [ "$mfd_code" != "302" ]; then
        macos_refuse fetch-failed "$(solstone_msg 163 "HTTP" "$mfd_code" "$mfd_url")"
    fi
    mfd_location=$(grep -i '^Location:' "$mfd_headers" | head -n 1 | awk '{print $2}' | tr -d '\r\n')
    if [ "$TEST_SEAM" -eq 1 ]; then
        case "$mfd_location" in
            "${MACOS_DOWNLOAD_ORIGIN}/${mfd_channel}/"*.dmg) ;;
            *) macos_refuse redirect-refused "$(solstone_msg 399)" ;;
        esac
    else
        case "$mfd_location" in
            "https://updates.solstone.app/${mfd_channel}/"*.dmg) ;;
            *) macos_refuse redirect-refused "$(solstone_msg 399)" ;;
        esac
    fi
    case "$mfd_location" in *'?'*|*'#'*|*'@'*) macos_refuse redirect-refused "$(solstone_msg 398)" ;; esac
    mfd_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 1 $CURL_RETRY_ALL_ERRORS --max-redirs 0 \
        -w "%{http_code}" -o "$mfd_dest" "$mfd_location") || mfd_code="000"
    if [ "$mfd_code" = "000" ]; then
        macos_refuse fetch-failed "$(solstone_msg 145 "$MAC_COMPONENT_NAME")"
    elif [ "$mfd_code" != "200" ]; then
        macos_refuse fetch-failed "$(solstone_msg 164 "HTTP" "$mfd_code" "$MAC_COMPONENT_NAME")"
    fi
    enforce_file_limit "$mfd_dest" 1073741824 "$(solstone_msg 142 "$MAC_COMPONENT_NAME")"
}

macos_install_component() {
    mic_component="$1"
    macos_component_identity "$mic_component"
    mic_destination="${MACOS_APPLICATIONS}/${MAC_COMPONENT_NAME}"

    if [ -e "$mic_destination" ] || [ -L "$mic_destination" ]; then
        macos_verify_app "$mic_destination" "$MAC_COMPONENT_ID" installed
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${mic_component}"
        log_info "$(solstone_msg 197 "$MAC_COMPONENT_NAME")"
        if [ "$OPT_DRY_RUN" -eq 0 ]; then
            return 0
        fi
    fi

    if [ ! -d "$MACOS_APPLICATIONS" ] || [ -L "$MACOS_APPLICATIONS" ]; then
        macos_refuse applications-unavailable "$(solstone_msg 198 "$MACOS_APPLICATIONS")"
    fi
    if [ "$OPT_DRY_RUN" -eq 0 ] && [ ! -w "$MACOS_APPLICATIONS" ]; then
        macos_refuse applications-unwritable "$(solstone_msg 200 "$MACOS_APPLICATIONS" "Finder")"
    fi

    mic_dmg="${SCRATCH_DIR}/${mic_component}.dmg"
    macos_fetch_dmg "$MAC_COMPONENT_ROUTE" "$MAC_COMPONENT_CHANNEL" "$mic_dmg"
    "$MACOS_CODESIGN" --verify --strict --verbose=2 "$mic_dmg" >/dev/null 2>&1 \
        || macos_refuse signature-invalid "$(solstone_msg 381 "$MAC_COMPONENT_NAME")"
    "$MACOS_SPCTL" --assess --type open --context context:primary-signature --verbose=2 "$mic_dmg" >/dev/null 2>&1 \
        || macos_refuse notarization-invalid "$(solstone_msg 255 "$MAC_COMPONENT_NAME")"

    mic_mount="${SCRATCH_DIR}/mount-${mic_component}"
    mkdir "$mic_mount" || macos_refuse mount-failed "$(solstone_msg 61 "$MAC_COMPONENT_NAME")"
    "$MACOS_HDIUTIL" attach "$mic_dmg" -mountpoint "$mic_mount" -nobrowse -readonly -quiet >/dev/null 2>&1 \
        || macos_refuse mount-failed "$(solstone_msg 60 "$MAC_COMPONENT_NAME")"
    MACOS_MOUNT_POINT="$mic_mount"
    mic_source="${mic_mount}/${MAC_COMPONENT_NAME}"
    macos_verify_app "$mic_source" "$MAC_COMPONENT_ID"
    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        "$MACOS_HDIUTIL" detach "$mic_mount" -quiet >/dev/null 2>&1 \
            || macos_refuse mount-failed "$(solstone_msg 49 "$MAC_COMPONENT_NAME")"
        MACOS_MOUNT_POINT=""
        return 0
    fi

    mic_stage_root=$(mktemp -d "${MACOS_APPLICATIONS}/.solstone-install.XXXXXX" 2>/dev/null) \
        || macos_refuse install-failed "$(solstone_msg 44 "$MACOS_APPLICATIONS")"
    MACOS_STAGE_ROOT="$mic_stage_root"
    mic_stage="${mic_stage_root}/${MAC_COMPONENT_NAME}"
    "$MACOS_DITTO" "$mic_source" "$mic_stage" >/dev/null 2>&1 \
        || macos_refuse install-failed "$(solstone_msg 99 "$MAC_COMPONENT_NAME" "$MACOS_APPLICATIONS")"
    macos_verify_app "$mic_stage" "$MAC_COMPONENT_ID"
    if [ -e "$mic_destination" ] || [ -L "$mic_destination" ]; then
        macos_refuse install-conflict "$(solstone_msg 25 "$MAC_COMPONENT_NAME")"
    fi
    mv -n "$mic_stage" "$mic_destination" \
        || macos_refuse install-failed "$(solstone_msg 55 "$MAC_COMPONENT_NAME" "$MACOS_APPLICATIONS")"
    if [ -e "$mic_stage" ] || [ -L "$mic_stage" ]; then
        macos_refuse install-conflict "$(solstone_msg 485 "$MAC_COMPONENT_NAME")"
    fi
    rmdir "$mic_stage_root" 2>/dev/null || true
    MACOS_STAGE_ROOT=""
    if ! "$MACOS_HDIUTIL" detach "$mic_mount" -quiet >/dev/null 2>&1; then
        log_info "$(solstone_msg 291 "$MAC_COMPONENT_NAME")"
    fi
    MACOS_MOUNT_POINT=""
    SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${mic_component}"
}

macos_cleanup() {
    if [ -n "${MACOS_MOUNT_POINT:-}" ]; then
        "$MACOS_HDIUTIL" detach "$MACOS_MOUNT_POINT" -quiet >/dev/null 2>&1 || true
    fi
    if [ -n "${MACOS_STAGE_ROOT:-}" ]; then
        case "$MACOS_STAGE_ROOT" in "$MACOS_APPLICATIONS"/.solstone-install.*) rm -rf -- "$MACOS_STAGE_ROOT" 2>/dev/null || true ;; esac
    fi
    cleanup_scratch
}

macos_selection_menu() {
    if [ "$OPT_NON_INTERACTIVE" -eq 1 ] || [ "$OPT_JSON" -eq 1 ]; then
        OPT_COMPONENTS="journal"
        return 0
    fi
    if ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
        OPT_COMPONENTS="journal"
        return 0
    fi
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 358 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 3 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 4 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 7 > /dev/tty)
    mac_tries=0
    while :; do
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 347 "Enter" > /dev/tty)
        read -r mac_choice < /dev/tty \
            || macos_refuse invalid-selection "$(solstone_msg 285)"
        case "$mac_choice" in
            1) OPT_COMPONENTS="all"; return 0 ;;
            ""|2) OPT_COMPONENTS="journal"; return 0 ;;
            3) OPT_COMPONENTS="app"; return 0 ;;
        esac
        mac_tries=$((mac_tries + 1))
        [ "$mac_tries" -lt 3 ] || macos_refuse invalid-selection "$(solstone_msg 191 "$mac_choice")"
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 199 "$mac_choice" > /dev/tty)
    done
}

run_macos() {
    macos_select_tools
    [ -n "${HOME:-}" ] \
        || macos_refuse home-unavailable "$(solstone_msg 10)"
    macos_check_version
    if [ "$OPT_LANE" != release ] || [ -n "$OPT_VERSION" ]; then
        macos_refuse unsupported-option "$(solstone_msg 396)"
    fi
    if [ "$OPT_UPGRADE" -eq 1 ]; then
        macos_refuse app-updates-in-app "$(solstone_msg 397)"
    fi
    if [ "$OPT_UNINSTALL" -eq 1 ]; then
        macos_refuse unsupported-option "$(solstone_msg 395)"
    fi
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] || [ "$OPT_PREFIX_EXPLICIT" -eq 1 ] || [ "$OPT_ORIGIN_EXPLICIT" -eq 1 ] \
        || [ "$OPT_NO_START" -eq 1 ] || [ "$OPT_NO_PATH" -eq 1 ] || [ "$OPT_NO_AUTO_UPDATE" -eq 1 ] \
        || [ "$OPT_CONFIRM_PACKAGE_COMMAND" -eq 1 ] || [ -n "$OPT_NO_START_COMPONENTS" ]; then
        macos_refuse unsupported-option "$(solstone_msg 373)"
    fi

    SCRATCH_DIR=$(mktemp -d /var/tmp/solstone-macos-install.XXXXXX 2>/dev/null || mktemp -d /tmp/solstone-macos-install.XXXXXX) \
        || macos_refuse scratch-unavailable "$(solstone_msg 47)"
    MACOS_MOUNT_POINT=""
    MACOS_STAGE_ROOT=""
    trap macos_cleanup 0
    trap 'macos_refuse interrupted "$(solstone_msg 176)"' HUP INT TERM
    chmod 0700 "$SCRATCH_DIR" || macos_refuse scratch-unavailable "$(solstone_msg 68)"

    if [ "$OPT_LIST" -eq 1 ]; then
        SELECTED_COMPONENTS="journal app"
        REPORT_COMPONENTS="$SELECTED_COMPONENTS"
        macos_report_exit success list "$(solstone_msg 27)"
    fi
    [ -n "$OPT_COMPONENTS" ] || macos_selection_menu
    case "$OPT_COMPONENTS" in
        all) SELECTED_COMPONENTS="journal app" ;;
        *)
            mac_raw_components=$(printf '%s' "$OPT_COMPONENTS" | tr ',' ' ')
            SELECTED_COMPONENTS=""
            for mac_component in $mac_raw_components; do
                case "$mac_component" in journal|app) ;; *) macos_refuse unknown-component "$(solstone_msg 472 "$mac_component")" ;; esac
                case " $SELECTED_COMPONENTS " in *" $mac_component "*) ;; *) SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }${mac_component}" ;; esac
            done
            [ -n "$SELECTED_COMPONENTS" ] || macos_refuse missing-value "$(solstone_msg 279 "--components")"
            ;;
    esac
    REPORT_COMPONENTS="$SELECTED_COMPONENTS"
    for mac_component in $SELECTED_COMPONENTS; do
        macos_install_component "$mac_component"
    done
    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        macos_report_exit success dry-run-completed "$(solstone_msg 328)"
    fi
    macos_report_exit success installed "$(solstone_msg 352)"
}

validate_url_security() {
    u="$1"
    case "$u" in
        *@*)
            report_exit "refusal" "url-userinfo" "$(solstone_msg 479 "$u")"
            ;;
    esac

    case "$u" in
        *#*)
            report_exit "refusal" "url-fragment" "$(solstone_msg 478 "$u")"
            ;;
    esac

    case "$u" in
        https://*)
            host_part=$(echo "$u" | sed -E 's|^https://([^/:]+).*|\1|')
            case "$host_part" in
                updates.solstone.app|127.0.0.1|localhost|::1|\[::1\])
                    ;;
                *)
                    report_exit "refusal" "url-insecure" "$(solstone_msg 165 "HTTPS" "$host_part")"
                    ;;
            esac
            ;;
        http://*)
            host_part=$(echo "$u" | sed -E 's|^http://([^/:]+).*|\1|')
            case "$host_part" in
                127.0.0.1|localhost|::1|\[::1\])
                    ;;
                *)
                    report_exit "refusal" "url-insecure" "$(solstone_msg 162 "HTTP" "$u")"
                    ;;
            esac
            ;;
        *)
            report_exit "refusal" "url-security-invalid" "$(solstone_msg 476 "$u")"
            ;;
    esac
}

validate_origin() {
    case "$OPT_ORIGIN" in
        *@*)
            report_exit "refusal" "url-userinfo" "$(solstone_msg 479 "$OPT_ORIGIN")"
            ;;
        *#*)
            report_exit "refusal" "url-fragment" "$(solstone_msg 478 "$OPT_ORIGIN")"
            ;;
        https://updates.solstone.app)
            return 0
            ;;
        http://127.0.0.1:*)
            if [ "$TEST_SEAM" -ne 1 ]; then
                report_exit "refusal" "origin-invalid" "$(solstone_msg 329 "https://updates.solstone.app")"
            fi
            origin_port=${OPT_ORIGIN#http://127.0.0.1:}
            case "$origin_port" in
                ""|0|0*|*[!0123456789]*)
                    report_exit "refusal" "origin-invalid" "$(solstone_msg 194 "$OPT_ORIGIN")"
                    ;;
            esac
            if [ "${#origin_port}" -gt 5 ] || [ "$origin_port" -gt 65535 ]; then
                report_exit "refusal" "origin-invalid" "$(solstone_msg 194 "$OPT_ORIGIN")"
            fi
            return 0
            ;;
        http://*|https://*)
            report_exit "refusal" "url-insecure" "$(solstone_msg 298 "$OPT_ORIGIN")"
            ;;
        *)
            report_exit "refusal" "origin-invalid" "$(solstone_msg 193 "$OPT_ORIGIN")"
            ;;
    esac
}

CATALOGUE_MAX_DIGITS=20
CATALOGUE_LATEST_MAX_BYTES=86

is_bare_coordinate() {
    candidate_version="$1"
    is_canonical_version "$candidate_version"
}

is_revised_coordinate() {
    rc_raw="$1"
    case "$rc_raw" in
        *-r*) ;;
        *) return 1 ;;
    esac
    rc_core="${rc_raw%-r*}"
    rc_rev="${rc_raw##*-r}"
    is_canonical_version "$rc_core" || return 1
    case "$rc_rev" in
        ""|0|0*|*[!0123456789]*) return 1 ;;
    esac
    [ "${#rc_rev}" -le 20 ] || return 1
    return 0
}

is_catalogue_coordinate() {
    is_bare_coordinate "$1" || is_revised_coordinate "$1"
}

validate_catalogue_identity() {
    vci_manifest_dir="$1"
    vci_schema="$2"
    vci_protocol="$3"
    vci_version="$4"
    vci_resolved="$5"
    if [ "$vci_protocol" != "1" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 271)"
    fi
    if [ "$vci_schema" = "1" ]; then
        if [ -f "${vci_manifest_dir}/catalogue_revision" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 344 "catalogue_revision")"
        fi
        if ! is_bare_coordinate "$vci_version"; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 270)"
        fi
        if [ "$vci_version" != "$vci_resolved" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 269)"
        fi
    elif [ "$vci_schema" = "2" ]; then
        if [ ! -f "${vci_manifest_dir}/catalogue_revision" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 345 "catalogue_revision")"
        fi
        vci_rev=$(cat "${vci_manifest_dir}/catalogue_revision")
        case "$vci_rev" in
            ""|0|0*|*[!0123456789]*)
                report_exit "refusal" "schema-invalid" "$(solstone_msg 261 "catalogue_revision")"
                ;;
        esac
        if [ "${#vci_rev}" -gt 20 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 260 "catalogue_revision")"
        fi
        if ! is_canonical_version "$vci_version"; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 270)"
        fi
        vci_journal_ver=$(cat "${vci_manifest_dir}/components/journal/version" 2>/dev/null || true)
        if [ "$vci_version" != "$vci_journal_ver" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 346)"
        fi
        vci_derived="${vci_version}-r${vci_rev}"
        if [ "$vci_derived" != "$vci_resolved" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 259)"
        fi
    else
        report_exit "refusal" "schema-invalid" "$(solstone_msg 475 "schema_version" "$vci_schema")"
    fi
}

is_canonical_version() {
    candidate_version="$1"
    case "$candidate_version" in
        ""|*[!0123456789.]*) return 1 ;;
    esac
    saved_ifs=$IFS
    IFS=.
    set -- $candidate_version
    IFS=$saved_ifs
    [ "$#" -eq 3 ] || return 1
    for version_part in "$@"; do
        case "$version_part" in
            ""|*[!0123456789]*) return 1 ;;
            0) ;;
            0*) return 1 ;;
        esac
        [ "${#version_part}" -le "$CATALOGUE_MAX_DIGITS" ] || return 1
    done
    return 0
}

validate_requested_coordinates() {
    validate_origin
    case "$OPT_PREFIX" in /*) ;; *) report_exit refusal prefix-invalid "$(solstone_msg 281 "--prefix")" ;; esac
    case "$OPT_PREFIX" in *'"'*|*\\*|*'$'*|*'`'*|*:*|*/../*|*/..|*/./*|*/.) report_exit refusal prefix-invalid "$(solstone_msg 40 "--prefix")" ;; esac
    if [ "$(printf '%s' "$OPT_PREFIX" | LC_ALL=C tr -d '[:cntrl:]')" != "$OPT_PREFIX" ]; then
        report_exit refusal prefix-invalid "$(solstone_msg 31 "--prefix")"
    fi
    if [ "$OPT_UPGRADE" -eq 1 ] && [ "$OPT_UNINSTALL" -eq 1 ]; then
        report_exit refusal conflicting-options "$(solstone_msg 35 "--upgrade" "--uninstall")"
    fi
    if [ "$OPT_LIST" -eq 1 ] && { [ "$OPT_UPGRADE" -eq 1 ] || [ "$OPT_UNINSTALL" -eq 1 ]; }; then
        report_exit refusal conflicting-options "$(solstone_msg 30 "--list" "--upgrade" "--uninstall")"
    fi
    case "$OPT_LANE" in
        release|staging|dev) ;;
        *) report_exit "refusal" "lane-invalid" "$(solstone_msg 196 "$OPT_LANE")" ;;
    esac
    if [ -n "$OPT_VERSION" ] && ! is_catalogue_coordinate "$OPT_VERSION"; then
        report_exit "refusal" "version-invalid" "$(solstone_msg 195 "$OPT_VERSION")"
    fi
}

revision_is_older() {
    current_revision="$1"
    required_revision="$2"
    if [ "${#current_revision}" -lt "${#required_revision}" ]; then
        return 0
    fi
    if [ "${#current_revision}" -gt "${#required_revision}" ]; then
        return 1
    fi
    LC_ALL=C awk -v current="$current_revision" -v required="$required_revision" '
        BEGIN { exit !("x" required > "x" current) }
    '
}

read_manifest_scalar() {
    cat "$1"
    printf x
}

validate_manifest_identity() {
    for required_scalar in schema_version protocol_version version lane platform_key_id minimum_installer_revision; do
        if [ ! -f "${manifest_dir}/${required_scalar}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 263 "$required_scalar")"
        fi
    done

    manifest_schema=$(read_manifest_scalar "${manifest_dir}/schema_version")
    manifest_schema=${manifest_schema%x}
    manifest_protocol=$(read_manifest_scalar "${manifest_dir}/protocol_version")
    manifest_protocol=${manifest_protocol%x}
    manifest_version=$(read_manifest_scalar "${manifest_dir}/version")
    manifest_version=${manifest_version%x}
    manifest_lane=$(read_manifest_scalar "${manifest_dir}/lane")
    manifest_lane=${manifest_lane%x}
    manifest_platform_key=$(read_manifest_scalar "${manifest_dir}/platform_key_id")
    manifest_platform_key=${manifest_platform_key%x}
    manifest_min_revision=$(read_manifest_scalar "${manifest_dir}/minimum_installer_revision")
    manifest_min_revision=${manifest_min_revision%x}

    validate_catalogue_identity "$manifest_dir" "$manifest_schema" "$manifest_protocol" "$manifest_version" "$RESOLVED_VERSION"

    case "$manifest_lane" in
        release|staging|dev) ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 265)" ;;
    esac
    if [ "$manifest_lane" != "$OPT_LANE" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 264)"
    fi
    if [ "${#manifest_platform_key}" -ne 16 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 268)"
    fi
    case "$manifest_platform_key" in
        *[!0123456789ABCDEF]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 268)" ;;
    esac
    if [ "$manifest_platform_key" != "$PLATFORM_KEY_ID" ]; then
        report_exit "refusal" "pin-mismatch" "$(solstone_msg 267)"
    fi
    case "$manifest_min_revision" in
        ""|0|0*|*[!0123456789]*)
            report_exit "refusal" "schema-invalid" "$(solstone_msg 266)"
            ;;
    esac
    if [ "${#manifest_min_revision}" -gt 20 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 266)"
    fi
    if revision_is_older "$INSTALLER_REVISION" "$manifest_min_revision"; then
        report_exit "refusal" "revision-too-old" "$(solstone_msg 273 "$manifest_min_revision" "$INSTALLER_REVISION")"
    fi
}

enforce_file_limit() {
    limited_file="$1"
    byte_limit="$2"
    response_label="$3"
    file_bytes=$(wc -c < "$limited_file" 2>/dev/null) || file_bytes=0
    if [ "$file_bytes" -gt "$byte_limit" ]; then
        rm -f "$limited_file"
        report_exit "refusal" "response-too-large" "$(solstone_msg 337 "$response_label" "$byte_limit")"
    fi
}

validate_latest_file() {
    latest_path="$1"
    latest_shape=$(od -An -tu1 -v "$latest_path" 2>/dev/null | awk '
        { for (i = 1; i <= NF; i++) bytes[++n] = $i }
        END {
            data_n = n
            if (n > 0 && bytes[n] == 10) {
                data_n--
                if (data_n > 0 && bytes[data_n] == 13) data_n--
            }
            if (data_n < 1) exit 1
            for (i = 1; i <= data_n; i++) {
                if (!((bytes[i] >= 48 && bytes[i] <= 57) || bytes[i] == 46 || bytes[i] == 45 || bytes[i] == 114)) exit 1
            }
            for (i = data_n + 1; i <= n; i++) {
                if (i == data_n + 1 && bytes[i] == 10 && i == n) continue
                if (i == data_n + 1 && bytes[i] == 13 && i + 1 == n && bytes[i + 1] == 10) continue
                if (i == n && bytes[i] == 10 && i - 1 == data_n + 1 && bytes[i - 1] == 13) continue
                exit 1
            }
            print data_n
        }
    ') || report_exit "refusal" "latest-invalid" "$(solstone_msg 253)"
    RESOLVED_VERSION=$(dd if="$latest_path" bs=1 count="$latest_shape" 2>/dev/null)
    if ! is_catalogue_coordinate "$RESOLVED_VERSION"; then
        report_exit "refusal" "latest-invalid" "$(solstone_msg 252)"
    fi
}

fetch_file_with_redirect_check() {
    src_url="$1"
    dest_path="$2"
    max_bytes="${3:-}"
    response_label="${4:-$(solstone_msg 144)}"

    validate_url_security "$src_url"
    log_info "$(solstone_msg 146 "${src_url##*/}")"
    init_authority=$(printf '%s\n' "$src_url" | sed -E 's|^([^:]+://[^/]+).*$|\1|')

    hdr_file="${SCRATCH_DIR}/headers.$$"
    rm -f "$hdr_file"

    if [ "$FETCH_TOOL" = "curl" ]; then
        detect_curl_retry_all_errors
        http_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 2 --retry-delay 1 $CURL_RETRY_ALL_ERRORS --max-redirs 0 -w "%{http_code}" -D "$hdr_file" -o "$dest_path" "$src_url") || http_code="000"
        if [ "$http_code" = "200" ]; then
            rm -f "$hdr_file"
            if [ -n "$max_bytes" ]; then
                enforce_file_limit "$dest_path" "$max_bytes" "$response_label"
            fi
            return 0
        elif [ "$http_code" = "301" ] || [ "$http_code" = "302" ] || [ "$http_code" = "307" ] || [ "$http_code" = "308" ]; then
            loc=$(grep -i '^Location:' "$hdr_file" | head -n 1 | awk '{print $2}' | tr -d '\r\n')
            rm -f "$hdr_file" "$dest_path"
            if [ -z "$loc" ]; then
                report_exit "refusal" "redirect-refused" "$(solstone_msg 333 "$src_url")"
            fi
            validate_url_security "$loc"
            case "$loc" in
                *\?*)
                    report_exit "refusal" "redirect-refused" "$(solstone_msg 334)"
                    ;;
            esac
            loc_authority=$(printf '%s\n' "$loc" | sed -E 's|^([^:]+://[^/]+).*$|\1|')
            if [ "$loc_authority" != "$init_authority" ]; then
                report_exit "refusal" "redirect-refused" "$(solstone_msg 334)"
            fi

            hop2_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 2 --retry-delay 1 $CURL_RETRY_ALL_ERRORS --max-redirs 0 -w "%{http_code}" -D "$hdr_file" -o "$dest_path" "$loc") || hop2_code="000"
            rm -f "$hdr_file"
            if [ "$hop2_code" = "200" ]; then
                if [ -n "$max_bytes" ]; then
                    enforce_file_limit "$dest_path" "$max_bytes" "$response_label"
                fi
                return 0
            else
                rm -f "$dest_path"
                if [ "$hop2_code" = "000" ]; then
                    report_exit "refusal" "fetch-failed" "$(solstone_msg 52 "$loc")"
                fi
                report_exit "refusal" "redirect-refused" "$(solstone_msg 276 "$hop2_code" "$loc")"
            fi
        else
            rm -f "$hdr_file" "$dest_path"
            if [ "$http_code" = "000" ]; then
                report_exit "refusal" "fetch-failed" "$(solstone_msg 52 "$src_url")"
            fi
            report_exit "refusal" "fetch-failed" "$(solstone_msg 163 "HTTP" "$http_code" "$src_url")"
        fi
    elif [ "$FETCH_TOOL" = "wget" ]; then
        if ! wget --no-config --tries=3 --waitretry=1 --retry-on-http-error=500,502,503,504 --connect-timeout=10 --timeout=120 --max-redirect=0 -q -O "$dest_path" "$src_url" 2>/dev/null; then
            report_exit "refusal" "fetch-failed" "$(solstone_msg 153 "$src_url")"
        fi
        if [ -n "$max_bytes" ]; then
            enforce_file_limit "$dest_path" "$max_bytes" "$response_label"
        fi
        return 0
    fi
}

digest_file() {
    df_sum=$(sha256sum "$1") || return 1
    printf '%s\n' "${df_sum%% *}"
}

verify_sha256() {
    file_path="$1"
    expected_hex="$2"
    actual_hex=$(digest_file "$file_path") || report_exit refusal digest-mismatch "$(solstone_msg 77 "$file_path")"
    if [ "$actual_hex" != "$expected_hex" ]; then
        report_exit "refusal" "digest-mismatch" "$(solstone_msg 356 "SHA256" "$file_path" "$expected_hex" "$actual_hex")"
    fi
}

verify_minisign_signature() {
    artifact_path="$1"
    sig_path="$2"
    pubkey="$3"

    if [ "$MINISIGN_MODE" = "builtin" ]; then
        if [ -z "$PQ_VERIFIER" ] || [ ! -f "$PQ_VERIFIER" ] || [ ! -x "$PQ_VERIFIER" ] || ! pq_check_root_provenance "$PQ_VERIFIER"; then
            report_exit refusal verifier-missing "$(solstone_msg 190 "solstone")"
        fi
        if ! "$PQ_VERIFIER" update --verify-minisig --pubkey "$pubkey" --file "$artifact_path" --sig "$sig_path" >/dev/null 2>&1; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$artifact_path")"
        fi
        return 0
    fi
    [ -x "$MINISIGN" ] || report_exit refusal verifier-missing "$(solstone_msg 274 "minisign")"
    if ! "$MINISIGN" -V -P "$pubkey" -m "$artifact_path" -x "$sig_path" >/dev/null 2>&1; then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$artifact_path")"
    fi
}

current_receipt_verification() {
    if [ "$PQ_ACTIVE" -eq 1 ]; then
        printf '%s\n' "minisign+ml-dsa-65"
    else
        printf '%s\n' "minisign"
    fi
}

current_verification_layers() {
    if [ "$PQ_ACTIVE" -eq 1 ]; then
        printf '%s\n' "minisign+ml-dsa-65+digest"
    else
        printf '%s\n' "minisign+digest"
    fi
}

pq_int_ge() {
    case "$1" in
        ""|0|0*|*[!0123456789]*) return 1 ;;
    esac
    ! revision_is_older "$1" "$2"
}

pq_check_safe_path_arg() {
    case "$1" in
        ""|*"
"*|*"$(printf '\r')"*)
            report_exit "refusal" "missing-value" "$(solstone_msg 280 "$2" "--help")"
            ;;
    esac
}

pq_strip_trailing_slashes() {
    psts_p="$1"
    while :; do
        case "$psts_p" in
            /) break ;;
            */) psts_p="${psts_p%/}" ;;
            *) break ;;
        esac
    done
    printf '%s\n' "$psts_p"
}

pq_path_has_dot_segments() {
    case "/$1/" in
        */./*|*/../*) return 0 ;;
    esac
    return 1
}

pq_receipt_has_section() {
    prhs_file="$1"
    prhs_section="$2"
    awk -v wanted="[$prhs_section]" '
        $0 == wanted { found = 1 }
        END { exit !found }
    ' "$prhs_file" 2>/dev/null
}

pq_stage_input_file() {
    psif_src=$(pq_strip_trailing_slashes "$1")
    psif_dst="$2"
    psif_max="$3"
    psif_label="$4"
    if [ -z "$psif_src" ] || [ -L "$psif_src" ] || [ ! -f "$psif_src" ] || [ ! -r "$psif_src" ]; then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$psif_label")"
    fi
    psif_bytes=$(wc -c < "$psif_src" 2>/dev/null | tr -d '[:space:]') || psif_bytes=""
    case "$psif_bytes" in
        ""|*[!0123456789]*)
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$psif_label")"
            ;;
    esac
    if [ "$psif_bytes" -gt "$psif_max" ]; then
        report_exit "refusal" "response-too-large" "$(solstone_msg 337 "$psif_label" "$psif_max")"
    fi
    if ! (umask 077 && cp -- "$psif_src" "$psif_dst" 2>/dev/null); then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$psif_label")"
    fi
    chmod 0600 "$psif_dst" 2>/dev/null || true
}

pq_canonicalize_executable() {
    pce_raw="$1"
    [ -n "$pce_raw" ] || return 1
    pce_resolved=$(readlink -f -- "$pce_raw" 2>/dev/null || true)
    [ -n "$pce_resolved" ] && [ -f "$pce_resolved" ] && [ -x "$pce_resolved" ] || return 1
    printf '%s\n' "$pce_resolved"
}

pq_check_root_provenance() {
    [ "$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)" -eq 0 ] || return 0
    pcrp_target=$(pq_strip_trailing_slashes "$1")
    case "$pcrp_target" in
        /*) ;;
        *) return 1 ;;
    esac
    ! pq_path_has_dot_segments "$pcrp_target" || return 1
    [ ! -L "$pcrp_target" ] && [ -f "$pcrp_target" ] && [ -x "$pcrp_target" ] || return 1
    pcrp_stat=$(stat -c '%u %a' "$pcrp_target" 2>/dev/null) || return 1
    set -- $pcrp_stat
    [ $# -eq 2 ] && [ "$1" = "0" ] || return 1
    case "$2" in ''|*[!0-7]*) return 1 ;; esac
    pcrp_oct="0${2}"
    [ $(( pcrp_oct & 0022 )) -eq 0 ] || return 1
    pcrp_dir=$(dirname -- "$pcrp_target")
    pcrp_hops=0
    pcrp_reached_root=0
    while [ "$pcrp_hops" -lt 64 ]; do
        [ ! -L "$pcrp_dir" ] && [ -d "$pcrp_dir" ] || return 1
        pcrp_dstat=$(stat -c '%u %a' "$pcrp_dir" 2>/dev/null) || return 1
        set -- $pcrp_dstat
        [ $# -eq 2 ] && [ "$1" = "0" ] || return 1
        case "$2" in ''|*[!0-7]*) return 1 ;; esac
        pcrp_doct="0${2}"
        [ $(( pcrp_doct & 0022 )) -eq 0 ] || return 1
        if [ "$pcrp_dir" = "/" ]; then
            pcrp_reached_root=1
            break
        fi
        pcrp_parent=$(dirname -- "$pcrp_dir")
        [ "$pcrp_parent" != "$pcrp_dir" ] || return 1
        pcrp_dir="$pcrp_parent"
        pcrp_hops=$((pcrp_hops + 1))
    done
    [ "$pcrp_reached_root" -eq 1 ] || return 1
    case "$pcrp_target" in
        */solstone)
            pcrp_sib="$(dirname -- "$pcrp_target")/solstone-core-sol"
            if [ -e "$pcrp_sib" ] || [ -L "$pcrp_sib" ]; then
                [ ! -L "$pcrp_sib" ] && [ -f "$pcrp_sib" ] && [ -x "$pcrp_sib" ] || return 1
                pcrp_sstat=$(stat -c '%u %a' "$pcrp_sib" 2>/dev/null) || return 1
                set -- $pcrp_sstat
                [ $# -eq 2 ] && [ "$1" = "0" ] || return 1
                case "$2" in ''|*[!0-7]*) return 1 ;; esac
                pcrp_soct="0${2}"
                [ $(( pcrp_soct & 0022 )) -eq 0 ] || return 1
            fi
            ;;
    esac
    return 0
}

pq_version_is_pre_update() {
    pvipu_raw="$1"
    case "$pvipu_raw" in
        0:*) pvipu_raw="${pvipu_raw#0:}" ;;
        *:*) return 1 ;;
    esac
    pvipu_core="${pvipu_raw%%-*}"
    case "$pvipu_core" in
        2.0.3[0-9]|2.0.4[0-8]) return 0 ;;
        *) return 1 ;;
    esac
}

pq_find_package_owned_verifier() {
    IPMV_BIN=""
    IPMV_VER=""
    IPMV_ROUTE=""
    ipmv_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
    if package_tools_faked; then
        [ "$ipmv_uid" -ne 0 ] && [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ] || return 1
        ipmv_found=0
        for ipmv_kind in deb rpm; do
            ipmv_file="${SOLSTONE_FAKE_PKG_DB}/${ipmv_kind}/solstone-journal"
            [ -e "$ipmv_file" ] || continue
            if [ ! -f "$ipmv_file" ] || [ ! -r "$ipmv_file" ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            fi
            set -- $(sed -n '1p' "$ipmv_file")
            if [ "$#" -ne 4 ] || { [ "$1" != "INSTALLED" ] && [ "$1" != "UNCONFIGURED" ]; } || [ "$2" != "solstone-journal" ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            fi
            IPMV_ROUTE="$ipmv_kind"
            IPMV_VER="$3"
            ipmv_found=1
            break
        done
        [ "$ipmv_found" -eq 1 ] || return 1
        case "$(installed_journal_command "$IPMV_VER")" in
            journal) return 3 ;;
        esac
        ipmv_cand="/usr/bin/solstone"
        [ -z "${SOLSTONE_FAKE_ROOT:-}" ] || ipmv_cand="${SOLSTONE_FAKE_ROOT}/usr/bin/solstone"
        IPMV_BIN=$(pq_canonicalize_executable "$ipmv_cand") \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        return 0
    fi

    if command -v dpkg-query >/dev/null 2>&1; then
        ipmv_rc=0
        ipmv_raw=$(dpkg-query -W -f='${db:Status-Abbrev}\t${Version}\n' solstone-journal 2>/dev/null) || ipmv_rc=$?
        if [ "$ipmv_rc" -eq 0 ]; then
            ipmv_lines=$(printf '%s\n' "$ipmv_raw" | awk 'NF > 0 { c++ } END { print c + 0 }')
            [ "$ipmv_lines" -eq 1 ] \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            ipmv_st=$(printf '%s\n' "$ipmv_raw" | awk -F '\t' 'NR == 1 { gsub(/[[:space:]]+/, "", $1); print $1 }')
            ipmv_v=$(printf '%s\n' "$ipmv_raw" | awk -F '\t' 'NR == 1 { gsub(/[[:space:]]+/, "", $2); print $2 }')
            case "$ipmv_st" in
                ii|iU|iF|iW|it)
                    [ -n "$ipmv_v" ] \
                        || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
                    IPMV_ROUTE="deb"
                    IPMV_VER="$ipmv_v"
                    ;;
                rc) ;;
                *)
                    report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
                    ;;
            esac
        elif [ "$ipmv_rc" -ne 1 ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        fi
    fi

    if [ -z "$IPMV_ROUTE" ] && command -v rpm >/dev/null 2>&1; then
        ipmv_rc=0
        ipmv_raw=$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' solstone-journal 2>/dev/null) || ipmv_rc=$?
        if [ "$ipmv_rc" -eq 0 ]; then
            ipmv_lines=$(printf '%s\n' "$ipmv_raw" | awk 'NF > 0 { c++ } END { print c + 0 }')
            [ "$ipmv_lines" -eq 1 ] \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            IPMV_ROUTE="rpm"
            IPMV_VER=$(printf '%s\n' "$ipmv_raw" | awk 'NR == 1 { gsub(/[[:space:]]+/, "", $0); print $0 }')
            [ -n "$IPMV_VER" ] \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        elif [ "$ipmv_rc" -ne 1 ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        fi
    fi

    [ -n "$IPMV_ROUTE" ] || return 1
    case "$(installed_journal_command "$IPMV_VER")" in
        journal) return 3 ;;
    esac

    ipmv_owned=0
    if [ "$IPMV_ROUTE" = "deb" ]; then
        if ipmv_s=$(dpkg-query -S /usr/bin/solstone 2>/dev/null); then
            if printf '%s\n' "$ipmv_s" | awk '
                {
                    idx = index($0, ": ")
                    if (idx == 0) next
                    pkg = substr($0, 1, idx - 1)
                    path = substr($0, idx + 2)
                    if (path == "/usr/bin/solstone" && (pkg == "solstone-journal" || pkg ~ /^solstone-journal:[A-Za-z0-9._-]+$/)) {
                        ok = 1
                    }
                }
                END { exit !ok }
            '; then
                ipmv_owned=1
            fi
        fi
    else
        if ipmv_qf=$(rpm -qf --qf '%{NAME}\n' /usr/bin/solstone 2>/dev/null) && [ "$ipmv_qf" = "solstone-journal" ]; then
            ipmv_owned=1
        fi
    fi
    [ "$ipmv_owned" -eq 1 ] \
        || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
    IPMV_BIN=$(pq_canonicalize_executable /usr/bin/solstone) \
        || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
    pq_check_root_provenance "$IPMV_BIN" \
        || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
    return 0
}

pq_nearest_existing_uid_gid() {
    pneu_cur="$1"
    pneu_hops=0
    while [ "$pneu_hops" -lt 64 ]; do
        if [ -L "$pneu_cur" ]; then
            return 1
        fi
        if [ -e "$pneu_cur" ]; then
            stat -c '%u %g' "$pneu_cur" 2>/dev/null
            return $?
        fi
        [ "$pneu_cur" != "/" ] || return 1
        pneu_next=$(dirname -- "$pneu_cur")
        [ "$pneu_next" != "$pneu_cur" ] || return 1
        pneu_cur="$pneu_next"
        pneu_hops=$((pneu_hops + 1))
    done
    return 1
}

pq_check_owner_path_prefix() {
    pcop_path="$1"
    pcop_base="$2"
    pcop_uid="$3"
    pcop_cur="$pcop_path"
    pcop_hops=0
    while [ "$pcop_hops" -lt 64 ]; do
        if [ -L "$pcop_cur" ]; then
            return 1
        fi
        if [ -e "$pcop_cur" ]; then
            [ -d "$pcop_cur" ] || return 1
            pcop_u=$(stat -c '%u' "$pcop_cur" 2>/dev/null || echo "")
            [ "$pcop_u" = "$pcop_uid" ] || return 1
        fi
        [ "$pcop_cur" != "$pcop_base" ] || return 0
        [ "$pcop_cur" != "/" ] || return 1
        pcop_next=$(dirname -- "$pcop_cur")
        [ "$pcop_next" != "$pcop_cur" ] || return 1
        pcop_cur="$pcop_next"
        pcop_hops=$((pcop_hops + 1))
    done
    return 1
}

pq_check_entry_owner() {
    pceo_path="$1"
    pceo_uid="${2:-}"
    [ -z "$pceo_uid" ] && return 0
    pceo_actual=$(stat -c '%u' "$pceo_path" 2>/dev/null || echo "")
    [ "$pceo_actual" = "$pceo_uid" ]
}

pq_check_state_tree_no_symlinks() {
    pcst_dir=$(pq_strip_trailing_slashes "$1")
    pcst_uid="${2:-}"
    [ -n "$pcst_dir" ] && [ ! -L "$pcst_dir" ] || return 1
    if [ -e "$pcst_dir" ]; then
        [ -d "$pcst_dir" ] || return 1
        pq_check_entry_owner "$pcst_dir" "$pcst_uid" || return 1
    fi
    pcst_auth="${pcst_dir}/update-auth"
    if [ -L "$pcst_auth" ]; then return 1; fi
    if [ -e "$pcst_auth" ]; then
        [ -d "$pcst_auth" ] || return 1
        pq_check_entry_owner "$pcst_auth" "$pcst_uid" || return 1
        if [ -L "${pcst_auth}/state.json" ]; then return 1; fi
        if [ -e "${pcst_auth}/state.json" ]; then
            [ -f "${pcst_auth}/state.json" ] || return 1
            pq_check_entry_owner "${pcst_auth}/state.json" "$pcst_uid" || return 1
        fi
        if [ -L "${pcst_auth}/update-auth.lock" ]; then return 1; fi
        if [ -e "${pcst_auth}/update-auth.lock" ]; then
            [ -f "${pcst_auth}/update-auth.lock" ] || return 1
            pq_check_entry_owner "${pcst_auth}/update-auth.lock" "$pcst_uid" || return 1
        fi
        if [ -L "${pcst_auth}/install.lock" ]; then return 1; fi
        if [ -e "${pcst_auth}/install.lock" ]; then
            [ -f "${pcst_auth}/install.lock" ] || return 1
            pq_check_entry_owner "${pcst_auth}/install.lock" "$pcst_uid" || return 1
        fi
        for pcst_subname in cache staging staged; do
            pcst_sub="${pcst_auth}/${pcst_subname}"
            if [ -L "$pcst_sub" ]; then return 1; fi
            if [ -e "$pcst_sub" ]; then
                [ -d "$pcst_sub" ] || return 1
                pq_check_entry_owner "$pcst_sub" "$pcst_uid" || return 1
                for pcst_cf in "${pcst_sub}"/* "${pcst_sub}"/.[!.]* "${pcst_sub}"/..?*; do
                    [ -e "$pcst_cf" ] || [ -L "$pcst_cf" ] || continue
                    [ ! -L "$pcst_cf" ] && [ -f "$pcst_cf" ] || return 1
                    pq_check_entry_owner "$pcst_cf" "$pcst_uid" || return 1
                done
            fi
        done
    fi
    return 0
}

pq_find_installed_verifier() {
    pfiv_recorded_prefix="$1"
    pfiv_standalone_prefix="${2:-}"
    pfiv_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
    pfiv_sa_clean=$(pq_strip_trailing_slashes "$STANDALONE_PREFIX")
    pfiv_sa_canon=""
    if [ -n "$pfiv_sa_clean" ] && [ -d "$pfiv_sa_clean" ]; then
        pfiv_sa_canon=$(readlink -f -- "$pfiv_sa_clean" 2>/dev/null || true)
    fi
    if [ -n "$pfiv_recorded_prefix" ]; then
        if [ "$TEST_SEAM" -eq 0 ]; then
            for pfiv_name in solstone solstone-core-sol; do
                pfiv_cand="${pfiv_recorded_prefix}/current/bin/${pfiv_name}"
                if [ ! -L "$pfiv_cand" ] && pfiv_res=$(pq_canonicalize_executable "$pfiv_cand") \
                    && pq_tree_owns_verifier_path "$pfiv_res" "$pfiv_recorded_prefix"; then
                    printf '%s\n' "$pfiv_res"
                    return 0
                fi
            done
            return 1
        fi
        pfiv_cand="${pfiv_recorded_prefix}/current/bin/solstone"
        if pfiv_res=$(pq_canonicalize_executable "$pfiv_cand"); then
            if [ "$pfiv_uid" -ne 0 ] || pq_check_root_provenance "$pfiv_res"; then
                printf '%s\n' "$pfiv_res"
                return 0
            fi
        fi
    fi
    if [ "$TEST_SEAM" -eq 0 ] && [ -n "$pfiv_standalone_prefix" ]; then
        for pfiv_name in solstone solstone-core-sol; do
            pfiv_cand="${pfiv_standalone_prefix}/current/bin/${pfiv_name}"
            if [ ! -L "$pfiv_cand" ] && pfiv_res=$(pq_canonicalize_executable "$pfiv_cand") \
                && pq_tree_owns_verifier_path "$pfiv_res" "$pfiv_standalone_prefix"; then
                printf '%s\n' "$pfiv_res"
                return 0
            fi
        done
        return 1
    fi
    pfiv_skip_opt=0
    if [ "$TEST_SEAM" -eq 0 ]; then
        pfiv_opt_clean=$(pq_strip_trailing_slashes "$OPT_PREFIX")
        if [ "$pfiv_opt_clean" = "$pfiv_sa_clean" ]; then
            pfiv_skip_opt=1
        elif [ -n "$pfiv_sa_canon" ] && [ -d "$pfiv_opt_clean" ]; then
            pfiv_opt_canon=$(readlink -f -- "$pfiv_opt_clean" 2>/dev/null || true)
            if [ "$pfiv_opt_canon" = "$pfiv_sa_canon" ]; then
                pfiv_skip_opt=1
            fi
        fi
    fi
    if [ "$pfiv_skip_opt" -eq 0 ]; then
        for pfiv_cand in "${OPT_PREFIX}/current/bin/solstone" "${OPT_PREFIX}/bin/solstone"; do
            if pfiv_res=$(pq_canonicalize_executable "$pfiv_cand"); then
                if [ "$pfiv_uid" -ne 0 ] || pq_check_root_provenance "$pfiv_res"; then
                    printf '%s\n' "$pfiv_res"
                    return 0
                fi
            fi
        done
    fi
    if [ "$TEST_SEAM" -ne 0 ]; then
        pfiv_cand="${STANDALONE_PREFIX}/current/bin/solstone"
        if pfiv_res=$(pq_canonicalize_executable "$pfiv_cand"); then
            if [ "$pfiv_uid" -ne 0 ] || pq_check_root_provenance "$pfiv_res"; then
                printf '%s\n' "$pfiv_res"
                return 0
            fi
        fi
    fi
    if [ "$pfiv_uid" -ne 0 ] && [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then
        for pfiv_cand in \
            "${SOLSTONE_FAKE_ROOT}/usr/bin/solstone" \
            "${SOLSTONE_FAKE_ROOT}/usr/local/bin/solstone"; do
            if pq_canonicalize_executable "$pfiv_cand"; then
                return 0
            fi
        done
    fi
    for pfiv_cand in /usr/bin/solstone /usr/local/bin/solstone; do
        if pfiv_res=$(pq_canonicalize_executable "$pfiv_cand"); then
            if [ "$pfiv_uid" -ne 0 ] || pq_check_root_provenance "$pfiv_res"; then
                printf '%s\n' "$pfiv_res"
                return 0
            fi
        fi
    done
    if [ "$pfiv_uid" -ne 0 ]; then
        if [ "$TEST_SEAM" -eq 0 ] && [ -z "$pfiv_standalone_prefix" ] && standalone_receipt_present; then
            return 1
        fi
        pfiv_path_bin=$(command -v solstone 2>/dev/null || true)
        if [ -n "$pfiv_path_bin" ] && pfiv_res=$(pq_canonicalize_executable "$pfiv_path_bin"); then
            if [ "$TEST_SEAM" -eq 0 ] && [ -z "$pfiv_standalone_prefix" ] && [ -n "$pfiv_sa_canon" ]; then
                case "$pfiv_res" in
                    "${pfiv_sa_canon}"/*) return 1 ;;
                esac
            fi
            printf '%s\n' "$pfiv_res"
            return 0
        fi
    fi
    return 1
}

pq_owner_data_dir() {
    case "${XDG_DATA_HOME:-}" in
        /*)
            podd_base=$(pq_strip_trailing_slashes "$XDG_DATA_HOME")
            if [ "$podd_base" = "/" ]; then
                printf '/solstone\n'
            else
                printf '%s/solstone\n' "$podd_base"
            fi
            ;;
        *)
            case "${HOME:-}" in
                /*)
                    podd_base=$(pq_strip_trailing_slashes "$HOME")
                    if [ "$podd_base" = "/" ]; then
                        printf '/.local/share/solstone\n'
                    else
                        printf '%s/.local/share/solstone\n' "$podd_base"
                    fi
                    ;;
                *) return 1 ;;
            esac
            ;;
    esac
}

pq_probe_verifier_capability() {
    ppvc_bin="$1"
    ppvc_pkg_ver="${2:-}"
    ppvc_rc=0
    ppvc_out=$(LC_ALL=C LANG=C SOL_SUPERVISOR_SPAWNED=1 "$ppvc_bin" update --verify-target 2>&1) || ppvc_rc=$?
    if [ "$ppvc_rc" -eq 2 ]; then
        case "$ppvc_out" in
            *"--verify-target --trust"*) return 0 ;;
        esac
    fi
    if [ "$ppvc_rc" -eq 64 ]; then
        case "$ppvc_out" in
            *"unrecognized flag: --verify-target"*) return 1 ;;
            *"Unsupported native solstone command."*)
                if [ -n "$ppvc_pkg_ver" ] && pq_version_is_pre_update "$ppvc_pkg_ver"; then
                    return 1
                fi
                ;;
        esac
    fi
    return 2
}

pq_pkg_owns_verifier_path() {
    ppovp_canon="$1"
    ppovp_route="$2"
    [ -n "$ppovp_canon" ] && [ ! -L "$ppovp_canon" ] && [ -f "$ppovp_canon" ] && [ -x "$ppovp_canon" ] || return 1
    ppovp_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
    if package_tools_faked; then
        [ "$ppovp_uid" -ne 0 ] && [ "$TEST_SEAM" -eq 1 ] || return 1
        ppovp_base="${SOLSTONE_FAKE_ROOT:-}"
        for ppovp_rel in /usr/bin/solstone /usr/bin/solstone-core-sol; do
            ppovp_exp=$(pq_canonicalize_executable "${ppovp_base}${ppovp_rel}" 2>/dev/null || true)
            if [ -n "$ppovp_exp" ] && [ "$ppovp_canon" = "$ppovp_exp" ]; then
                return 0
            fi
        done
        return 1
    fi
    case "$ppovp_canon" in
        /usr/bin/solstone|/usr/bin/solstone-core-sol|/bin/solstone|/bin/solstone-core-sol) ;;
        *) return 1 ;;
    esac
    pq_check_root_provenance "$ppovp_canon" || return 1
    if [ "$ppovp_route" = "deb" ]; then
        ppovp_s=$(dpkg-query -S "$ppovp_canon" 2>/dev/null) || return 1
        printf '%s\n' "$ppovp_s" | awk -v want="$ppovp_canon" '
            {
                idx = index($0, ": ")
                if (idx == 0) next
                pkg = substr($0, 1, idx - 1)
                path = substr($0, idx + 2)
                if (path == want && (pkg == "solstone-journal" || pkg ~ /^solstone-journal:[A-Za-z0-9._-]+$/)) {
                    ok = 1
                }
            }
            END { exit !ok }
        '
        return $?
    elif [ "$ppovp_route" = "rpm" ]; then
        ppovp_qf=$(rpm -qf --qf '%{NAME}\n' "$ppovp_canon" 2>/dev/null) || return 1
        [ "$ppovp_qf" = "solstone-journal" ]
        return $?
    fi
    return 1
}

pq_tree_owns_verifier_path() {
    ptovp_canon=$(pq_strip_trailing_slashes "$1")
    ptovp_prefix=$(pq_strip_trailing_slashes "$2")
    case "$ptovp_canon" in
        /*) ;;
        *) return 1 ;;
    esac
    case "$ptovp_prefix" in
        /*) ;;
        *) return 1 ;;
    esac
    ! pq_path_has_dot_segments "$ptovp_prefix" || return 1
    [ ! -L "$ptovp_canon" ] && [ -f "$ptovp_canon" ] && [ -x "$ptovp_canon" ] || return 1
    pq_check_root_provenance "$ptovp_canon" || return 1
    [ ! -L "$ptovp_prefix" ] && [ -d "$ptovp_prefix" ] || return 1
    [ ! -L "${ptovp_prefix}/versions" ] && [ -d "${ptovp_prefix}/versions" ] || return 1
    [ -L "${ptovp_prefix}/current" ] || return 1
    ptovp_link=$(readlink "${ptovp_prefix}/current" 2>/dev/null || true)
    case "$ptovp_link" in
        versions/*) ptovp_entry="${ptovp_link#versions/}" ;;
        *) return 1 ;;
    esac
    case "$ptovp_entry" in
        ""|.|..|*/*) return 1 ;;
    esac
    ptovp_dest="${ptovp_prefix}/versions/${ptovp_entry}"
    [ ! -L "$ptovp_dest" ] && [ -d "$ptovp_dest" ] || return 1
    ptovp_bin="${ptovp_dest}/bin"
    [ ! -L "$ptovp_bin" ] && [ -d "$ptovp_bin" ] || return 1
    ptovp_bin_canon=$(readlink -f -- "$ptovp_bin" 2>/dev/null || true)
    [ -n "$ptovp_bin_canon" ] && [ -d "$ptovp_bin_canon" ] || return 1
    for ptovp_name in solstone solstone-core-sol; do
        ptovp_cand="${ptovp_bin}/${ptovp_name}"
        if [ -L "$ptovp_cand" ] || [ ! -f "$ptovp_cand" ] || [ ! -x "$ptovp_cand" ]; then
            continue
        fi
        ptovp_cur=$(readlink -f -- "$ptovp_cand" 2>/dev/null || true)
        [ "$ptovp_cur" = "${ptovp_bin_canon}/${ptovp_name}" ] || continue
        if [ "$ptovp_canon" = "$ptovp_cur" ]; then
            if [ "$ptovp_name" = "solstone" ]; then
                ptovp_sib="${ptovp_bin}/solstone-core-sol"
                ptovp_sib_ok=0
                if [ -e "$ptovp_sib" ] || [ -L "$ptovp_sib" ]; then
                    [ ! -L "$ptovp_sib" ] && [ -f "$ptovp_sib" ] && [ -x "$ptovp_sib" ] || return 1
                    ptovp_sib_canon=$(readlink -f -- "$ptovp_sib" 2>/dev/null || true)
                    [ "$ptovp_sib_canon" = "${ptovp_bin_canon}/solstone-core-sol" ] || return 1
                    pq_check_root_provenance "$ptovp_sib_canon" || return 1
                    ptovp_sib_ok=1
                fi
                ptovp_hdr=$(LC_ALL=C dd if="$ptovp_cand" bs=2 count=1 2>/dev/null | tr -d '\0' || true)
                if [ "$ptovp_hdr" = "#!" ] && grep -Fq 'solstone-core-sol' "$ptovp_cand" 2>/dev/null; then
                    [ "$ptovp_sib_ok" -eq 1 ] || return 1
                fi
            fi
            return 0
        fi
    done
    return 1
}

pq_positive_standalone_prefix() {
    PPSP_LANE=""
    case "${HOME:-}" in
        /*) ;;
        *) return 1 ;;
    esac
    ! pq_path_has_dot_segments "$HOME" || return 1
    ppsp_pfx=$(pq_strip_trailing_slashes "$STANDALONE_PREFIX")
    [ -n "$ppsp_pfx" ] && [ ! -L "$ppsp_pfx" ] && [ -d "$ppsp_pfx" ] || return 1
    ppsp_rcpt="${ppsp_pfx}/install-receipt"
    [ ! -L "$ppsp_rcpt" ] && [ -f "$ppsp_rcpt" ] && [ -r "$ppsp_rcpt" ] || return 1
    ppsp_sz=$(wc -c < "$ppsp_rcpt" 2>/dev/null | tr -d '[:space:]') || return 1
    case "$ppsp_sz" in
        ""|*[!0123456789]*) return 1 ;;
    esac
    [ "$ppsp_sz" -le 4096 ] || return 1
    for ppsp_key in schema_version journal_version lane origin route signature_verification role service_policy setup_status; do
        plain_receipt_value "$ppsp_rcpt" "$ppsp_key" >/dev/null 2>&1 || return 1
    done
    [ "$(plain_receipt_value "$ppsp_rcpt" schema_version 2>/dev/null || true)" = "1" ] || return 1
    [ "$(plain_receipt_value "$ppsp_rcpt" route 2>/dev/null || true)" = "tree" ] || return 1
    [ "$(plain_receipt_value "$ppsp_rcpt" signature_verification 2>/dev/null || true)" = "verified" ] || return 1
    [ "$(plain_receipt_value "$ppsp_rcpt" origin 2>/dev/null || true)" = "$OPT_ORIGIN" ] || return 1
    ppsp_ver=$(plain_receipt_value "$ppsp_rcpt" journal_version 2>/dev/null || true)
    ppsp_lane=$(plain_receipt_value "$ppsp_rcpt" lane 2>/dev/null || true)
    ppsp_role=$(plain_receipt_value "$ppsp_rcpt" role 2>/dev/null || true)
    ppsp_policy=$(plain_receipt_value "$ppsp_rcpt" service_policy 2>/dev/null || true)
    ppsp_setup=$(plain_receipt_value "$ppsp_rcpt" setup_status 2>/dev/null || true)
    case "${ppsp_role}:${ppsp_setup}:${ppsp_policy}" in
        journal:complete:start|journal:complete:no-start|journal:pending:start|journal:pending:no-start|journal:pending:none|cli:not-applicable:none) ;;
        *) return 1 ;;
    esac
    is_canonical_version "$ppsp_ver" || return 1
    case "$(installed_journal_command "$ppsp_ver")" in
        journal) return 1 ;;
    esac
    case "$ppsp_lane" in
        release|staging|dev) ;;
        *) return 1 ;;
    esac
    [ ! -L "${ppsp_pfx}/versions" ] && [ -d "${ppsp_pfx}/versions" ] && [ -L "${ppsp_pfx}/current" ] || return 1
    ppsp_link=$(readlink "${ppsp_pfx}/current" 2>/dev/null || true)
    case "$ppsp_link" in
        versions/*) ppsp_entry="${ppsp_link#versions/}" ;;
        *) return 1 ;;
    esac
    case "$ppsp_entry" in
        ""|.|..|*/*) return 1 ;;
    esac
    ppsp_dest="${ppsp_pfx}/versions/${ppsp_entry}"
    [ ! -L "$ppsp_dest" ] && [ -d "$ppsp_dest" ] && [ ! -L "${ppsp_dest}/bin" ] && [ -d "${ppsp_dest}/bin" ] || return 1
    for ppsp_f in .release .archive-sha256; do
        [ ! -L "${ppsp_dest}/${ppsp_f}" ] && [ -f "${ppsp_dest}/${ppsp_f}" ] && [ -r "${ppsp_dest}/${ppsp_f}" ] || return 1
        ppsp_fsz=$(wc -c < "${ppsp_dest}/${ppsp_f}" 2>/dev/null | tr -d '[:space:]') || return 1
        case "$ppsp_fsz" in
            ""|*[!0123456789]*) return 1 ;;
        esac
        [ "$ppsp_fsz" -le 4096 ] || return 1
    done
    ppsp_digest=$(cat "${ppsp_dest}/.archive-sha256" 2>/dev/null || true)
    case "$ppsp_digest" in
        ""|*[!0123456789abcdef]*) return 1 ;;
    esac
    [ "${#ppsp_digest}" -eq 64 ] || return 1
    [ "$ppsp_entry" = "${ppsp_ver}-$(printf '%s' "$ppsp_digest" | cut -c1-12)" ] || return 1
    [ "$(plain_receipt_value "${ppsp_dest}/.release" version 2>/dev/null || true)" = "$ppsp_ver" ] || return 1
    if { [ ! -L "${ppsp_dest}/bin/solstone" ] && [ -f "${ppsp_dest}/bin/solstone" ] && [ -x "${ppsp_dest}/bin/solstone" ]; } \
        || { [ ! -L "${ppsp_dest}/bin/solstone-core-sol" ] && [ -f "${ppsp_dest}/bin/solstone-core-sol" ] && [ -x "${ppsp_dest}/bin/solstone-core-sol" ]; }; then
        PPSP_LANE="$ppsp_lane"
        return 0
    fi
    return 1
}

pq_canonical_dir_target() {
    pcdt_cur=$(pq_strip_trailing_slashes "$1")
    [ -n "$pcdt_cur" ] || return 1
    case "$pcdt_cur" in
        /*) ;;
        *) return 1 ;;
    esac
    ! pq_path_has_dot_segments "$pcdt_cur" || return 1
    pcdt_suffix=""
    pcdt_hops=0
    while [ "$pcdt_hops" -lt 64 ]; do
        [ ! -L "$pcdt_cur" ] || return 1
        if [ -e "$pcdt_cur" ]; then
            [ -d "$pcdt_cur" ] || return 1
            pcdt_base=$(readlink -f -- "$pcdt_cur" 2>/dev/null || true)
            [ -n "$pcdt_base" ] || return 1
            if [ -z "$pcdt_suffix" ]; then
                printf '%s\n' "$pcdt_base"
            elif [ "$pcdt_base" = "/" ]; then
                printf '%s\n' "$pcdt_suffix"
            else
                printf '%s%s\n' "$pcdt_base" "$pcdt_suffix"
            fi
            return 0
        fi
        pcdt_seg=$(basename -- "$pcdt_cur")
        case "$pcdt_seg" in
            ""|.|..) return 1 ;;
        esac
        pcdt_suffix="/${pcdt_seg}${pcdt_suffix}"
        pcdt_next=$(dirname -- "$pcdt_cur")
        [ "$pcdt_next" != "$pcdt_cur" ] || return 1
        pcdt_cur="$pcdt_next"
        pcdt_hops=$((pcdt_hops + 1))
    done
    return 1
}

pq_prepare_durable_state() {
    ppds_dir="$1"
    if [ -z "$ppds_dir" ] || [ -L "$ppds_dir" ]; then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
    fi
    ppds_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
    ppds_data_owner=""
    ppds_data_group=""
    IPM_DROP_OWNER=0
    IPM_DROP_UID=""
    IPM_DROP_GID=""
    IPM_DROP_TOOL=""
    IPM_DROP_BIN=""
    IPM_OWNER_BASE=""
    IPM_TARGET_STATE_DIR="$ppds_dir"
    PQ_STATE_OWNER_UID=""
    if [ "$ppds_uid" -eq 0 ]; then
        ppds_ug=$(pq_nearest_existing_uid_gid "$ppds_dir") \
            || report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        set -- $ppds_ug
        ppds_data_owner="${1:-}"
        ppds_data_group="${2:-}"
        case "$ppds_data_owner:$ppds_data_group" in
            *[!0-9:]*|*:*[!0-9]*|:*)
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
                ;;
        esac
    fi
    if [ "$ppds_uid" -eq 0 ] && [ "$ppds_data_owner" != "0" ]; then
        case "$ppds_data_owner" in
            ""|0|0*|*[!0-9]*)
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
                ;;
        esac
        if [ -n "${SUDO_UID:-}" ]; then
            case "${SUDO_UID}:${SUDO_GID:-}" in
                [1-9]*:[1-9]*) ;;
                *) report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")" ;;
            esac
            case "${SUDO_UID}${SUDO_GID}" in
                *[!0-9]*) report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")" ;;
            esac
            if [ "$SUDO_UID" != "$ppds_data_owner" ]; then
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
            fi
            IPM_DROP_GID="$SUDO_GID"
        else
            ppds_pw_gid=$(awk -F: -v u="$ppds_data_owner" '$3 == u { c++; g = $4 } END { if (c == 1 && g ~ /^[1-9][0-9]*$/) print g }' /etc/passwd 2>/dev/null || true)
            if [ -z "$ppds_pw_gid" ]; then
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
            fi
            IPM_DROP_GID="$ppds_pw_gid"
        fi
        ppds_sys_path="/usr/sbin:/usr/bin:/sbin:/bin"
        if IPM_DROP_BIN=$(PATH="$ppds_sys_path" command -v setpriv 2>/dev/null); then
            IPM_DROP_TOOL="setpriv"
        elif IPM_DROP_BIN=$(PATH="$ppds_sys_path" command -v chroot 2>/dev/null); then
            IPM_DROP_TOOL="chroot"
        else
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        case "${XDG_DATA_HOME:-}" in
            /*) IPM_OWNER_BASE="${XDG_DATA_HOME%/}" ;;
            *) IPM_OWNER_BASE="${HOME%/}" ;;
        esac
        if [ -z "$IPM_OWNER_BASE" ] || [ "$IPM_OWNER_BASE" = "/" ]; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        pq_check_owner_path_prefix "$ppds_dir" "$IPM_OWNER_BASE" "$ppds_data_owner" \
            || report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        pq_check_state_tree_no_symlinks "$ppds_dir" "$ppds_data_owner" \
            || report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        IPM_DROP_OWNER=1
        IPM_DROP_UID="$ppds_data_owner"
        PQ_STATE_OWNER_UID="$ppds_data_owner"
    else
        ppds_expect_uid=""
        if [ "$ppds_uid" -eq 0 ]; then
            ppds_expect_uid="0"
            PQ_STATE_OWNER_UID="0"
        fi
        if [ ! -e "$ppds_dir" ]; then
            if ! (umask 077 && mkdir -p -- "$ppds_dir" 2>/dev/null); then
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
            fi
        fi
        if [ ! -d "$ppds_dir" ] || ! pq_check_state_tree_no_symlinks "$ppds_dir" "$ppds_expect_uid"; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        ppds_canon=$(readlink -f -- "$ppds_dir" 2>/dev/null || true)
        if [ -z "$ppds_canon" ] || [ ! -d "$ppds_canon" ]; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        PQ_STATE_DIR="$ppds_canon"
    fi
}

pq_commit_durable_trust() {
    pcdt_trust="$1"
    if [ "$IPM_DROP_OWNER" -eq 1 ]; then
        pcdt_drop_dir=$(umask 077; mktemp -d /var/tmp/.solstone-pq-trust.XXXXXXXXXX 2>/dev/null || true)
        if [ -z "$pcdt_drop_dir" ] || [ ! -d "$pcdt_drop_dir" ]; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        PQ_TRUST_DROP_DIR="$pcdt_drop_dir"
        if ! cp -- "$pcdt_trust" "${pcdt_drop_dir}/trust.cbor" \
            || ! chmod 0600 "${pcdt_drop_dir}/trust.cbor" \
            || ! chown "${IPM_DROP_UID}:${IPM_DROP_GID}" "$pcdt_drop_dir" "${pcdt_drop_dir}/trust.cbor"; then
            rm -rf -- "$pcdt_drop_dir" 2>/dev/null || true
            PQ_TRUST_DROP_DIR=""
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        pcdt_vt_rc=0
        if [ "$IPM_DROP_TOOL" = "setpriv" ]; then
            "$IPM_DROP_BIN" --reuid="$IPM_DROP_UID" --regid="$IPM_DROP_GID" --clear-groups -- \
                "$PQ_VERIFIER" update --verify-trust \
                --trust "${pcdt_drop_dir}/trust.cbor" \
                --state-dir "$IPM_TARGET_STATE_DIR" >/dev/null 2>&1 || pcdt_vt_rc=$?
        else
            "$IPM_DROP_BIN" --userspec="${IPM_DROP_UID}:${IPM_DROP_GID}" --groups="" / \
                "$PQ_VERIFIER" update --verify-trust \
                --trust "${pcdt_drop_dir}/trust.cbor" \
                --state-dir "$IPM_TARGET_STATE_DIR" >/dev/null 2>&1 || pcdt_vt_rc=$?
        fi
        rm -rf -- "$pcdt_drop_dir" 2>/dev/null || true
        PQ_TRUST_DROP_DIR=""
        if [ "$pcdt_vt_rc" -ne 0 ]; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        pq_check_owner_path_prefix "$IPM_TARGET_STATE_DIR" "$IPM_OWNER_BASE" "$IPM_DROP_UID" \
            || report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        if [ ! -d "$IPM_TARGET_STATE_DIR" ] || [ -L "$IPM_TARGET_STATE_DIR" ] \
            || [ ! -f "${IPM_TARGET_STATE_DIR}/update-auth/state.json" ] || [ -L "${IPM_TARGET_STATE_DIR}/update-auth/state.json" ] \
            || ! pq_check_state_tree_no_symlinks "$IPM_TARGET_STATE_DIR" "$IPM_DROP_UID"; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        pcdt_canon=$(readlink -f -- "$IPM_TARGET_STATE_DIR" 2>/dev/null || true)
        if [ -z "$pcdt_canon" ] || [ ! -d "$pcdt_canon" ]; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
        PQ_STATE_DIR="$pcdt_canon"
    else
        if ! "$PQ_VERIFIER" update --verify-trust \
            --trust "$pcdt_trust" \
            --state-dir "$PQ_STATE_DIR" >/dev/null 2>&1; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
        fi
    fi
}

pq_desktop_verifier() (
    pdv_data=$1 pdv_prefix=$2 pdv_arch=$3 pdv_origin=$4 pdv_pending=$5 pdv_version=$6
    pdv_receipt="$pdv_data/install.conf"
    pdv_uid=$(PATH=/usr/sbin:/usr/bin:/sbin:/bin id -u) || exit 1
    [ "$pdv_uid" -gt 0 ] || exit 1
    [ -d "$pdv_data" ] && [ ! -L "$pdv_data" ] && [ -f "$pdv_receipt" ] && [ ! -L "$pdv_receipt" ] || exit 1
    for pdv_other in /etc/solstone/install.conf "$HOME/.local/solstone-journal/install-receipt" "$pdv_prefix/install-receipt" "$pdv_prefix/current"; do
        if [ "$RESUME_NATIVE_REMOVAL" -eq 1 ] && [ "$pdv_other" = "$pdv_prefix/install-receipt" ]; then continue; fi
        [ ! -e "$pdv_other" ] && [ ! -L "$pdv_other" ] || exit 1
    done
    [ "$pdv_prefix" != / ] && [ "$(readlink -f -- "$pdv_prefix")" = "$pdv_prefix" ] || exit 1
    pdv_values=$(LC_ALL=C awk -v prefix="$pdv_prefix" -v arch="$pdv_arch" -v origin="$pdv_origin" -v pending="$pdv_pending" -v version="$pdv_version" -v removing="$OPT_UNINSTALL" '
        function uint(v) {
            return v ~ /^(0|[1-9][0-9]*)$/ && (length(v)<20 || (length(v)==20 && ("x" v)<="x18446744073709551615"))
        }
        function semver(v, p) {return split(v,p,/[.]/)==3 && uint(p[1]) && uint(p[2]) && uint(p[3])}
        function coord(v, p,n) {
            n=split(v,p,/-r/)
            return semver(p[1]) && (n==1 || (n==2 && uint(p[2]) && p[2]!="0"))
        }
        function newer(v,w, p,q,i) {
            if (split(v,p,/[.]|-r/)==3) p[4]="0"
            if (split(w,q,/[.]|-r/)==3) q[4]="0"
            for (i=1; i<=4; i++) {
                if (length(p[i])!=length(q[i])) return length(p[i])>length(q[i])
                if (("x" p[i])!=("x" q[i])) return ("x" p[i])>("x" q[i])
            }
            return 0
        }
        function common(s) {
            return a[s,"prefix"]==prefix && a[s,"origin"]==origin && a[s,"arch"]==arch &&
                a[s,"lane"]=="release" && a[s,"route"]=="tree" && coord(a[s,"platform_version"]) &&
                ((removing && s==j) || (uint(a[s,"installer_revision"]) && a[s,"installer_revision"]+0>=37))
        }
        function signed_tree(s) {
            return common(s) && (a[s,"verification"]=="minisign" || a[s,"verification"]=="minisign+ml-dsa-65")
        }
        /^$/ {next}
        /^\[/ {if (seen[$0]++) bad=1; s=$0; n++; next}
        {
            split_at=index($0,"=")
            key=substr($0,1,split_at-1)
            if (s=="" || split_at<2 || key !~ /^[a-z0-9_]+$/ || ((s,key) in a)) bad=1
            a[s,key]=substr($0,split_at+1)
        }
        END {
            h="[solstone]"; d="[component:desktop]"; j="[component:" pending "]"
            if (bad || n!=(pending=="" ? 2 : 3) || !signed_tree(h) || !signed_tree(d) ||
                a[h,"schema_version"]!="1" || a[h,"phase"]!="complete" ||
                a[d,"role"]!="desktop" || a[d,"status"]!="installed" ||
                a[d,"no_start"] !~ /^[01]$/ || a[d,"no_path"] !~ /^[01]$/) exit 1
            if (pending!="" && (pending !~ /^(journal|cli)$/ || !common(j) || a[j,"role"]!=pending ||
                (removing && a[j,"status"]!="installed") ||
                (!removing && (a[j,"status"]!="pending" || !((j,"prior_version") in a) || a[j,"prior_version"]!="")) ||
                !semver(a[j,"version"]) || (version!="" && a[j,"version"]!=version))) exit 1
            v=a[d,"version"]; t=a[d,"current_target"]; r=a[d,"executable_relpath"]; sha=a[d,"executable_sha256"]
            archive=a[d,"archive_sha256"]
            if (newer(a[d,"platform_version"],a[h,"platform_version"]) ||
                length(archive)!=64 || archive !~ /^[0-9a-f]+$/ || t!=v "-" substr(archive,1,12)) exit 1
            if (!semver(v) || index(t,v "-")!=1 || length(t)!=length(v)+13 || substr(t,length(v)+2) !~ /^[0-9a-f]+$/ ||
                length(sha)!=64 || sha !~ /^[0-9a-f]+$/ ||
                a[d,"current"]!=prefix "/opt/solstone/desktop/current" ||
                a[d,"public_path"]!=prefix "/bin/solstone-linux" ||
                (r!="solstone-linux" && r!="bin/solstone-linux" && r!="usr/bin/solstone-linux" &&
                 r!="solstone-linux-" v "-linux-" arch "/bin/solstone-linux")) exit 1
            print t, r, sha
        }
    ' "$pdv_receipt") || exit 1
    pdv_target=${pdv_values%% *}
    pdv_rel=${pdv_values#* }
    pdv_rel=${pdv_rel% *}
    pdv_sha=${pdv_values##* }
    pdv_root="$pdv_prefix/opt/solstone/desktop"
    pdv_public="$pdv_prefix/bin/solstone-linux"
    pdv_bin="$pdv_root/$pdv_target/$pdv_rel"
    [ "$(readlink -- "$pdv_root/current")" = "$pdv_target" ] &&
        [ "$(readlink -- "$pdv_public")" = "$pdv_root/current/$pdv_rel" ] &&
        [ "$(readlink -f -- "$pdv_prefix/bin")" = "$pdv_prefix/bin" ] &&
        [ "$(readlink -f -- "$pdv_public")" = "$pdv_bin" ] &&
        [ -f "$pdv_bin" ] && [ -x "$pdv_bin" ] && [ ! -L "$pdv_bin" ] || exit 1
    pdv_sum=$(sha256sum < "$pdv_bin") || exit 1
    [ "${pdv_sum%% *}" = "$pdv_sha" ] || exit 1
    printf '%s\n' "$pdv_bin"
)

desktop_recovery_missing() {
    report_exit refusal verifier-missing "$(solstone_msg 136 "--components desktop")"
}

desktop_recovery_fields() {
    drf_file=$1
    [ -f "$drf_file" ] && [ ! -L "$drf_file" ] || return 1
    [ "$(stat -c %u "$drf_file")" = "$(id -u)" ] || return 1
    for drf_section in solstone component:desktop; do
        [ "$(receipt_value "$drf_file" "$drf_section" origin)" = "$DEFAULT_ORIGIN" ] || return 1
        [ "$(receipt_value "$drf_file" "$drf_section" lane)" = release ] || return 1
        [ "$(receipt_value "$drf_file" "$drf_section" arch)" = "$HOST_ARCH" ] || return 1
        [ "$(receipt_value "$drf_file" "$drf_section" route)" = tree ] || return 1
        case "$(receipt_value "$drf_file" "$drf_section" verification)" in minisign|minisign+ml-dsa-65) ;; *) return 1 ;; esac
    done
    drf_coord=$(receipt_value "$drf_file" component:desktop platform_version) || return 1
    drf_floor=$(receipt_value "$drf_file" solstone platform_version) || return 1
    drf_version=$(receipt_value "$drf_file" component:desktop version) || return 1
    drf_rel=$(receipt_value "$drf_file" component:desktop executable_relpath) || return 1
    drf_archive=$(receipt_value "$drf_file" component:desktop archive_sha256) || return 1
    drf_exec=$(receipt_value "$drf_file" component:desktop executable_sha256) || return 1
    is_catalogue_coordinate "$drf_coord" && is_catalogue_coordinate "$drf_floor" && is_canonical_version "$drf_version" || return 1
    app_tree_relpath_valid desktop "$drf_version" "$HOST_ARCH" solstone-linux "$drf_rel" || return 1
    [ "${#drf_archive}" -eq 64 ] && [ "${#drf_exec}" -eq 64 ] || return 1
    case "$drf_archive$drf_exec" in *[!a-f0-9]*) return 1 ;; esac
    [ "$(receipt_value "$drf_file" component:desktop current_target)" = "$drf_version-$(printf '%s' "$drf_archive" | cut -c1-12)" ]
}

save_desktop_identity() (
    umask 077
    desktop_recovery_fields "$ipm_tree_rcpt" || exit 1
    [ -d "$ipm_data_dir/update-auth" ] && [ ! -L "$ipm_data_dir/update-auth" ] || exit 1
    sdi_tmp=$(mktemp "$ipm_data_dir/update-auth/.desktop.XXXXXX") || exit 1
    if ! cat "$ipm_tree_rcpt" >"$sdi_tmp" || ! mv -Tf "$sdi_tmp" "$PQ_RECOVERY_FILE"; then
        rm -f "$sdi_tmp"
        exit 1
    fi
)

desktop_removal_ids() (
    dri_root="$OPT_PREFIX/opt/solstone/desktop"
    dri_target=$(receipt_value "$ipm_tree_rcpt" component:desktop current_target) || exit 1
    for dri_dir in "$dri_root" "$dri_root/$dri_target"; do
        [ ! -L "$dri_dir" ] || exit 1
        [ -e "$dri_dir" ] || break
        [ -d "$dri_dir" ] || exit 1
        stat -c '%d:%i:%W' "$dri_dir" || exit 1
    done
)

check_desktop_removal() {
    cdr_file="$ipm_data_dir/desktop-removal"
    [ -f "$cdr_file" ] && [ ! -L "$cdr_file" ] || return 1
    desktop_removal_ids >"$SCRATCH_DIR/remaining-ids" || return 1
    head -n "$(wc -l <"$SCRATCH_DIR/remaining-ids")" "$cdr_file" >"$SCRATCH_DIR/expected-ids" &&
        cmp -s "$SCRATCH_DIR/expected-ids" "$SCRATCH_DIR/remaining-ids"
}

desktop_recovery_context() {
    [ "$HOST_OS" = linux ] && [ "$(id -u)" -gt 0 ] && [ "$OPT_LANE" = release ] &&
        [ "$OPT_ORIGIN" = "$DEFAULT_ORIGIN" ] && [ "$OPT_ROUTE" = tree ] &&
        [ "$OPT_COMPONENTS" = desktop ] && [ "$ipm_explicit" -eq 0 ] &&
        [ "$ipm_pkg_rcpt_present" -eq 0 ] && [ "$ipm_pv_rc" -eq 1 ] &&
        [ -z "$ipm_standalone_jprefix" ] && [ "$ipm_tree_rcpt_unusable" -eq 0 ] &&
        [ ! -L "$ipm_data_dir" ] && [ ! -L "$ipm_data_dir/update-auth" ] &&
        [ -f "$ipm_data_dir/update-auth/state.json" ] && [ ! -L "$ipm_data_dir/update-auth/state.json" ] || return 1
    for drc_path in "$OPT_PREFIX/bin/solstone-linux" "$OPT_PREFIX/current" "$OPT_PREFIX/install-receipt" "$STANDALONE_PREFIX/install-receipt"; do
        [ ! -e "$drc_path" ] && [ ! -L "$drc_path" ] || return 1
    done
    if [ "$OPT_UNINSTALL" -eq 1 ]; then
        [ -f "$ipm_tree_rcpt" ] && cmp -s "$ipm_tree_rcpt" "$PQ_RECOVERY_FILE" && check_desktop_removal
    else
        [ "$OPT_UPGRADE" -eq 0 ] && [ ! -e "$ipm_tree_rcpt" ] && [ ! -L "$ipm_tree_rcpt" ] &&
            [ ! -e "$OPT_PREFIX/opt/solstone/desktop" ] && [ ! -L "$OPT_PREFIX/opt/solstone/desktop" ]
    fi
}

recover_desktop_verifier() {
    desktop_recovery_context || desktop_recovery_missing
    desktop_recovery_fields "$PQ_RECOVERY_FILE" || desktop_recovery_missing
    PQ_RECOVERY_DIGEST=$(digest_file "$PQ_RECOVERY_FILE") || desktop_recovery_missing
    rdv_name="solstone-linux-$drf_version-linux-$HOST_ARCH.tar.gz"
    rdv_archive="$SCRATCH_DIR/desktop-recovery.tar.gz"
    fetch_file_with_redirect_check "$DEFAULT_ORIGIN/solstone/release/$drf_coord/$rdv_name" "$rdv_archive"
    verify_sha256 "$rdv_archive" "$drf_archive"
    PQ_RECOVERED="$SCRATCH_DIR/desktop-verifier"
    tar -xOzf "$rdv_archive" -- "$drf_rel" >"$PQ_RECOVERED" || desktop_recovery_missing
    verify_sha256 "$PQ_RECOVERED" "$drf_exec"
    chmod 0700 "$PQ_RECOVERED" || desktop_recovery_missing
    ipm_hard_detected=1
}

desktop_verifier_missing() {
    report_exit refusal verifier-missing "$(solstone_msg 190 "solstone-linux")"
}

installed_desktop_verifier() {
    [ "$HOST_OS" = linux ] && [ "$OPT_ROUTE" = tree ] && [ "$OPT_LANE" = release ] \
        && [ "$OPT_ORIGIN" = "$DEFAULT_ORIGIN" ] && [ -n "$ipm_data_dir" ] \
        && [ "$ipm_pkg_rcpt_present" -eq 0 ] && [ "$ipm_pv_rc" -eq 1 ] || return 1
    pq_desktop_verifier "$ipm_data_dir" "$OPT_PREFIX" "$HOST_ARCH" "$OPT_ORIGIN" "$PQ_DESKTOP_PENDING" ""
}

native_removal_identity() (
    [ -d "$OPT_PREFIX/versions" ] && [ ! -L "$OPT_PREFIX/versions" ] || exit 1
    nri_id=$(stat -c '%d:%i:%W' "$OPT_PREFIX/versions") || exit 1
    nri_digest=$(digest_file "$ipm_tree_rcpt") || exit 1
    printf '%s %s\n' "$nri_id" "$nri_digest"
)

resume_native_removal() {
    rnr_file="$ipm_data_dir/native-removal"
    [ "$OPT_UNINSTALL" -eq 1 ] && [ -f "$rnr_file" ] && [ ! -L "$rnr_file" ] || return 1
    rnr_expected=$(native_removal_identity) && [ "$rnr_expected" = "$(cat "$rnr_file")" ]
}

init_pq_mode() {
    ipm_explicit=0
    if [ -n "$OPT_PQ_VERIFIER" ] || [ -n "$OPT_PQ_TRUST" ] || [ -n "$OPT_PQ_OFFER" ] || [ -n "$OPT_PQ_STATE_DIR" ]; then
        if [ -z "$OPT_PQ_VERIFIER" ] || [ -z "$OPT_PQ_TRUST" ] || [ -z "$OPT_PQ_OFFER" ]; then
            report_exit "refusal" "missing-value" "$(solstone_msg 280 "--pq-verifier" "--help")"
        fi
        pq_check_safe_path_arg "$OPT_PQ_VERIFIER" "--pq-verifier"
        pq_check_safe_path_arg "$OPT_PQ_TRUST" "--pq-trust"
        pq_check_safe_path_arg "$OPT_PQ_OFFER" "--pq-offer"
        if [ -n "$OPT_PQ_STATE_DIR" ]; then
            pq_check_safe_path_arg "$OPT_PQ_STATE_DIR" "--pq-state-dir"
        fi
        ipm_explicit=1
    fi

    ipm_hard_detected=0
    ipm_soft_detected=0
    ipm_requires_prod_origin=0
    ipm_recorded_jprefix=""
    ipm_recorded_jlane=""
    ipm_tree_records_journal=0
    ipm_recorded_jprefix_conflict=0
    ipm_tree_rcpt_unusable=0
    ipm_pkg_rcpt_present=0
    ipm_pkg_records_journal=0
    ipm_pkg_rcpt_unusable=0
    ipm_standalone_jprefix=""
    ipm_standalone_lane=""

    ipm_tree_rcpt=$(tree_receipt_path)
    if [ -e "$ipm_tree_rcpt" ] || [ -L "$ipm_tree_rcpt" ]; then
        if [ -L "$ipm_tree_rcpt" ] || [ ! -f "$ipm_tree_rcpt" ] || [ ! -r "$ipm_tree_rcpt" ]; then
            ipm_tree_rcpt_unusable=1
        else
            ipm_tree_hard=0
            ipm_tree_soft=0
            if [ "$(receipt_value "$ipm_tree_rcpt" solstone verification 2>/dev/null || true)" = "minisign+ml-dsa-65" ]; then
                ipm_tree_hard=1
            fi
            for ipm_comp in journal cli desktop tmux; do
                if [ "$(receipt_value "$ipm_tree_rcpt" "component:${ipm_comp}" verification 2>/dev/null || true)" = "minisign+ml-dsa-65" ]; then
                    ipm_tree_hard=1
                fi
            done
            ipm_tree_has_j=0
            ipm_tree_has_c=0
            if pq_receipt_has_section "$ipm_tree_rcpt" "component:journal"; then
                ipm_tree_has_j=1
                ipm_tree_records_journal=1
            fi
            if pq_receipt_has_section "$ipm_tree_rcpt" "component:cli"; then
                ipm_tree_has_c=1
                ipm_tree_records_journal=1
            fi
            if [ "$ipm_tree_has_j" -eq 1 ] && [ "$ipm_tree_has_c" -eq 1 ]; then
                ipm_recorded_jprefix_conflict=1
            fi
            for ipm_comp in journal cli; do
                ipm_jp=$(receipt_value "$ipm_tree_rcpt" "component:${ipm_comp}" prefix 2>/dev/null || true)
                if [ -n "$ipm_jp" ]; then
                    ipm_recorded_jprefix="$ipm_jp"
                    ipm_jl=$(receipt_value "$ipm_tree_rcpt" "component:${ipm_comp}" lane 2>/dev/null || true)
                    if [ -f "${ipm_jp}/install-receipt" ] && [ ! -L "${ipm_jp}/install-receipt" ] && [ -r "${ipm_jp}/install-receipt" ]; then
                        if [ -z "$ipm_jl" ]; then
                            ipm_jl=$(plain_receipt_value "${ipm_jp}/install-receipt" lane 2>/dev/null || true)
                        fi
                        if [ "$(plain_receipt_value "${ipm_jp}/install-receipt" pq_verification 2>/dev/null || true)" = "verified" ]; then
                            ipm_tree_hard=1
                            if [ "$(plain_receipt_value "${ipm_jp}/install-receipt" origin 2>/dev/null || true)" = "https://updates.solstone.app" ]; then
                                ipm_requires_prod_origin=1
                            fi
                        fi
                        ipm_brev=$(plain_receipt_value "${ipm_jp}/install-receipt" bootstrap_revision 2>/dev/null || true)
                        if pq_int_ge "$ipm_brev" 5; then
                            ipm_tree_soft=1
                            if [ "$(plain_receipt_value "${ipm_jp}/install-receipt" origin 2>/dev/null || true)" = "https://updates.solstone.app" ]; then
                                ipm_requires_prod_origin=1
                            fi
                        fi
                    fi
                    case "$ipm_jl" in
                        release|staging|dev) ipm_recorded_jlane="$ipm_jl" ;;
                    esac
                fi
            done
            if [ "$ipm_recorded_jprefix_conflict" -eq 1 ]; then
                ipm_recorded_jprefix=""
                ipm_recorded_jlane=""
            fi
            if [ "$ipm_tree_hard" -eq 1 ]; then
                ipm_hard_detected=1
            fi
            if [ "$ipm_tree_soft" -eq 1 ]; then
                ipm_soft_detected=1
            fi
            if [ "$ipm_tree_hard" -eq 1 ] || [ "$ipm_tree_soft" -eq 1 ]; then
                if [ "$(receipt_value "$ipm_tree_rcpt" solstone origin 2>/dev/null || true)" = "https://updates.solstone.app" ]; then
                    ipm_requires_prod_origin=1
                fi
            fi
        fi
    fi

    for ipm_ir in "${OPT_PREFIX}/install-receipt" "${STANDALONE_PREFIX}/install-receipt"; do
        if [ -f "$ipm_ir" ] && [ ! -L "$ipm_ir" ] && [ -r "$ipm_ir" ]; then
            ipm_ir_hit=0
            if [ "$(plain_receipt_value "$ipm_ir" pq_verification 2>/dev/null || true)" = "verified" ]; then
                ipm_hard_detected=1
                ipm_ir_hit=1
            fi
            ipm_brev=$(plain_receipt_value "$ipm_ir" bootstrap_revision 2>/dev/null || true)
            if pq_int_ge "$ipm_brev" 5; then
                ipm_soft_detected=1
                ipm_ir_hit=1
            fi
            if [ "$ipm_ir_hit" -eq 1 ]; then
                if [ "$(plain_receipt_value "$ipm_ir" origin 2>/dev/null || true)" = "https://updates.solstone.app" ]; then
                    ipm_requires_prod_origin=1
                fi
            fi
        fi
    done

    ipm_pkg_rcpt=$(package_receipt_path)
    if [ -e "$ipm_pkg_rcpt" ] || [ -L "$ipm_pkg_rcpt" ]; then
        if [ -L "$ipm_pkg_rcpt" ] || [ ! -f "$ipm_pkg_rcpt" ] || [ ! -r "$ipm_pkg_rcpt" ]; then
            ipm_pkg_rcpt_unusable=1
            ipm_pkg_rcpt_present=1
        elif ! package_receipt_records_nothing "$ipm_pkg_rcpt"; then
            ipm_pkg_rcpt_present=1
            if pq_receipt_has_section "$ipm_pkg_rcpt" "component:journal" \
                || pq_receipt_has_section "$ipm_pkg_rcpt" "component:cli"; then
                ipm_pkg_records_journal=1
            fi
            ipm_pkg_hard=0
            ipm_pkg_soft=0
            if [ "$(receipt_value "$ipm_pkg_rcpt" solstone verification 2>/dev/null || true)" = "minisign+ml-dsa-65" ]; then
                ipm_pkg_hard=1
            fi
            for ipm_comp in journal cli desktop tmux; do
                if [ "$(receipt_value "$ipm_pkg_rcpt" "component:${ipm_comp}" verification 2>/dev/null || true)" = "minisign+ml-dsa-65" ]; then
                    ipm_pkg_hard=1
                fi
            done
            ipm_prev=$(receipt_value "$ipm_pkg_rcpt" solstone installer_revision 2>/dev/null || true)
            if pq_int_ge "$ipm_prev" 24; then
                if [ "$ipm_pkg_records_journal" -eq 1 ]; then
                    ipm_pkg_soft=1
                fi
            fi
            if [ "$ipm_pkg_hard" -eq 1 ]; then
                ipm_hard_detected=1
            fi
            if [ "$ipm_pkg_soft" -eq 1 ]; then
                ipm_soft_detected=1
            fi
            if [ "$ipm_pkg_hard" -eq 1 ] || [ "$ipm_pkg_soft" -eq 1 ]; then
                if [ "$(receipt_value "$ipm_pkg_rcpt" solstone origin 2>/dev/null || true)" = "https://updates.solstone.app" ]; then
                    ipm_requires_prod_origin=1
                fi
            fi
        fi
    fi

    ipm_data_dir=$(pq_owner_data_dir 2>/dev/null || true)
    if [ -n "$ipm_data_dir" ]; then
        if [ -L "$ipm_data_dir" ] || [ -L "${ipm_data_dir}/update-auth" ] \
            || [ -e "${ipm_data_dir}/update-auth/state.json" ] || [ -L "${ipm_data_dir}/update-auth/state.json" ]; then
            ipm_hard_detected=1
        fi
    fi

    ipm_locked_pkg_verifier=""
    ipm_pkg_ver=""
    ipm_pv_rc=1
    if [ "$ipm_explicit" -eq 1 ] || [ -z "$ipm_recorded_jprefix" ]; then
        ipm_pv_rc=0
        pq_find_package_owned_verifier || ipm_pv_rc=$?
        if [ "$ipm_pv_rc" -eq 0 ]; then
            ipm_locked_pkg_verifier="$IPMV_BIN"
            ipm_pkg_ver="$IPMV_VER"
            if [ "$ipm_hard_detected" -eq 0 ] && [ "$ipm_soft_detected" -eq 0 ]; then
                ipm_soft_detected=1
                if [ "$TEST_SEAM" -eq 0 ]; then
                    ipm_requires_prod_origin=1
                fi
            fi
        fi
    fi

    if [ "$ipm_pv_rc" -eq 1 ] \
        && [ "$ipm_pkg_rcpt_unusable" -eq 0 ] && [ "$ipm_pkg_records_journal" -eq 0 ] \
        && [ "$ipm_tree_rcpt_unusable" -eq 0 ] && [ "$ipm_tree_records_journal" -eq 0 ] \
        && pq_positive_standalone_prefix; then
        ipm_standalone_jprefix="$STANDALONE_PREFIX"
        ipm_standalone_lane="$PPSP_LANE"
    fi

    PQ_RECOVERY_FILE="$ipm_data_dir/update-auth/desktop-install.conf"
    if [ -n "$ipm_data_dir" ] && { [ -e "$PQ_RECOVERY_FILE" ] || [ -L "$PQ_RECOVERY_FILE" ]; } \
        && { [ ! -e "$ipm_tree_rcpt" ] || { [ "$OPT_UNINSTALL" -eq 1 ] && [ ! -L "$OPT_PREFIX/bin/solstone-linux" ]; }; }; then
        recover_desktop_verifier
    elif [ "$ipm_explicit" -eq 0 ] && [ "$ipm_hard_detected" -eq 1 ] \
        && [ "$ipm_tree_records_journal" -eq 1 ] && [ "$ipm_recorded_jprefix" = "$OPT_PREFIX" ] \
        && [ ! -e "$OPT_PREFIX/current" ] && [ ! -L "$OPT_PREFIX/current" ] \
        && { { [ ! -e "$OPT_PREFIX/install-receipt" ] && [ ! -L "$OPT_PREFIX/install-receipt" ]; } || resume_native_removal; }; then
        if pq_receipt_has_section "$ipm_tree_rcpt" component:journal; then
            PQ_DESKTOP_PENDING=journal
        else
            PQ_DESKTOP_PENDING=cli
        fi
        if [ "$OPT_UNINSTALL" -eq 1 ]; then
            [ "$OPT_COMPONENTS" = "$PQ_DESKTOP_PENDING" ] || desktop_verifier_missing
            if [ -e "$OPT_PREFIX/versions" ] || [ -L "$OPT_PREFIX/versions" ]; then
                resume_native_removal || desktop_verifier_missing
                RESUME_NATIVE_REMOVAL=1
            fi
        fi
        ipm_pv_rc=0
        pq_find_package_owned_verifier || ipm_pv_rc=$?
        PQ_DESKTOP=$(installed_desktop_verifier) || desktop_verifier_missing
    elif [ "$ipm_tree_records_journal" -eq 0 ] && [ "$ipm_pv_rc" -eq 1 ] \
        && [ "$ipm_pkg_rcpt_present" -eq 0 ] && [ -z "$ipm_standalone_jprefix" ] \
        && [ -f "$ipm_tree_rcpt" ] && pq_receipt_has_section "$ipm_tree_rcpt" component:desktop \
        && { [ "$ipm_explicit" -eq 1 ] || [ "$ipm_hard_detected" -eq 1 ]; } \
        && { [ "$TEST_SEAM" -eq 0 ] || [ "$ipm_explicit" -eq 0 ] || [ "$OPT_ROUTE_EXPLICIT" -eq 1 ]; }; then
        PQ_DESKTOP=$(installed_desktop_verifier) || desktop_verifier_missing
        if [ "$ipm_explicit" -eq 1 ]; then
            if ! { [ "$pa_duplicate" -eq 0 ] && [ "$OPT_PQ_VERIFIER" = "$PQ_DESKTOP" ] && [ "$OPT_UPGRADE" -eq 1 ] \
                && [ "$OPT_COMPONENTS" = desktop ] && [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] \
                && [ "$OPT_PREFIX_EXPLICIT" -eq 1 ] && [ "$OPT_NON_INTERACTIVE" -eq 1 ] \
                && [ "$OPT_JSON" -eq 1 ] && [ "$OPT_NO_PATH" -eq 1 ] && [ -n "$OPT_VERSION" ] \
                && [ -n "$OPT_PQ_STATE_DIR" ] && [ "$OPT_YES" -eq 0 ] && [ "$OPT_LIST" -eq 0 ] \
                && [ "$OPT_DRY_RUN" -eq 0 ] && [ "$OPT_CONFIRM_PACKAGE_COMMAND" -eq 0 ] \
                && [ -z "$OPT_NO_START_COMPONENTS" ] \
                && [ "$OPT_NO_START" = "$(receipt_value "$ipm_tree_rcpt" component:desktop no_start)" ]; }; then
                desktop_verifier_missing
            fi
        fi
    fi

    if [ "$ipm_explicit" -eq 1 ]; then
        if [ "$ipm_requires_prod_origin" -eq 1 ] && [ "$OPT_ORIGIN" != "https://updates.solstone.app" ]; then
            report_exit "refusal" "origin-invalid" "$(solstone_msg 329 "https://updates.solstone.app")"
        fi
        ipm_raw_verifier=$(pq_strip_trailing_slashes "$OPT_PQ_VERIFIER")
        if [ -z "$ipm_raw_verifier" ] || [ -L "$ipm_raw_verifier" ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        fi
        PQ_VERIFIER=$(pq_canonicalize_executable "$ipm_raw_verifier") \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        pq_check_root_provenance "$PQ_VERIFIER" \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"

        ipm_exp_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
        ipm_explicit_pkg_route=0
        case "${OPT_ROUTE:-}" in
            package|deb|rpm) ipm_explicit_pkg_route=1 ;;
        esac
        ipm_is_pkg_ctx="$ipm_explicit_pkg_route"
        if [ "$ipm_pv_rc" -eq 0 ] || [ "$ipm_pkg_rcpt_present" -eq 1 ] || [ "$ipm_exp_uid" -eq 0 ] || [ "$TEST_SEAM" -eq 0 ]; then
            ipm_is_pkg_ctx=1
        fi

        ipm_bound_tree_prefix=""
        ipm_bound_tree_lane=""
        if [ -n "$PQ_DESKTOP" ]; then
            [ "$PQ_VERIFIER" = "$PQ_DESKTOP" ] || desktop_verifier_missing
            ipm_is_pkg_ctx=1
        elif [ "$ipm_pv_rc" -eq 0 ]; then
            pq_pkg_owns_verifier_path "$PQ_VERIFIER" "$IPMV_ROUTE" \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        elif [ "$ipm_pv_rc" -eq 3 ]; then
            if [ "$ipm_exp_uid" -eq 0 ] || [ "$TEST_SEAM" -eq 0 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            fi
        elif [ "$ipm_pkg_rcpt_unusable" -eq 1 ] || [ "$ipm_pkg_records_journal" -eq 1 ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        elif [ "$ipm_is_pkg_ctx" -eq 1 ]; then
            if [ "$ipm_tree_rcpt_unusable" -eq 1 ] || [ "$ipm_recorded_jprefix_conflict" -eq 1 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            elif [ -n "$ipm_recorded_jprefix" ]; then
                pq_tree_owns_verifier_path "$PQ_VERIFIER" "$ipm_recorded_jprefix" \
                    || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
                ipm_bound_tree_prefix="$ipm_recorded_jprefix"
                ipm_bound_tree_lane="$ipm_recorded_jlane"
            elif [ "$ipm_tree_records_journal" -eq 1 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            elif [ "$ipm_explicit_pkg_route" -eq 0 ] && [ -n "$ipm_standalone_jprefix" ]; then
                pq_tree_owns_verifier_path "$PQ_VERIFIER" "$ipm_standalone_jprefix" \
                    || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
                ipm_bound_tree_prefix="$ipm_standalone_jprefix"
                ipm_bound_tree_lane="$ipm_standalone_lane"
            elif [ "$ipm_exp_uid" -eq 0 ] || [ "$TEST_SEAM" -eq 0 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
            fi
        fi

        if [ -n "$ipm_bound_tree_lane" ] && [ "$ipm_bound_tree_lane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 388 "$ipm_bound_tree_prefix" "$ipm_bound_tree_lane" "--lane" "$ipm_bound_tree_lane")"
        fi

        PQ_TRUST="${SCRATCH_DIR}/pq-trust.cbor"
        PQ_OFFER="${SCRATCH_DIR}/pq-offer.cose"

        ipm_bind_state="$ipm_is_pkg_ctx"
        if [ -n "$ipm_data_dir" ] && { [ -L "$ipm_data_dir" ] || [ -L "${ipm_data_dir}/update-auth" ] \
            || [ -e "${ipm_data_dir}/update-auth/state.json" ] || [ -L "${ipm_data_dir}/update-auth/state.json" ]; }; then
            ipm_bind_state=1
        fi
        if [ "$ipm_bind_state" -eq 1 ]; then
            if [ -z "$ipm_data_dir" ] || [ -L "$ipm_data_dir" ]; then
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
            fi
            ipm_canon_owner=$(pq_canonical_dir_target "$ipm_data_dir" 2>/dev/null || true)
            if [ -z "$ipm_canon_owner" ]; then
                report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "trust.cbor")"
            fi
            if [ -n "$OPT_PQ_STATE_DIR" ]; then
                ipm_raw_sdir=$(pq_strip_trailing_slashes "$OPT_PQ_STATE_DIR")
                if [ -z "$ipm_raw_sdir" ] || [ -L "$ipm_raw_sdir" ] || [ ! -d "$ipm_raw_sdir" ]; then
                    report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$OPT_PQ_STATE_DIR")"
                fi
                ipm_canon_opt=$(readlink -f -- "$ipm_raw_sdir" 2>/dev/null || true)
                if [ -z "$ipm_canon_opt" ] || [ "$ipm_canon_opt" != "$ipm_canon_owner" ]; then
                    report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$OPT_PQ_STATE_DIR")"
                fi
            fi
            pq_prepare_durable_state "$ipm_data_dir"
            pq_stage_input_file "$OPT_PQ_TRUST" "$PQ_TRUST" 1048576 "trust.cbor"
            pq_commit_durable_trust "$PQ_TRUST"
        else
            if [ -n "$OPT_PQ_STATE_DIR" ]; then
                ipm_raw_sdir=$(pq_strip_trailing_slashes "$OPT_PQ_STATE_DIR")
                if [ -z "$ipm_raw_sdir" ] || [ -L "$ipm_raw_sdir" ] || [ ! -d "$ipm_raw_sdir" ] \
                    || ! pq_check_state_tree_no_symlinks "$ipm_raw_sdir"; then
                    report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$OPT_PQ_STATE_DIR")"
                fi
                PQ_STATE_DIR=$(readlink -f -- "$ipm_raw_sdir" 2>/dev/null || true)
                if [ -z "$PQ_STATE_DIR" ] || [ ! -d "$PQ_STATE_DIR" ]; then
                    report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$OPT_PQ_STATE_DIR")"
                fi
            fi
            pq_stage_input_file "$OPT_PQ_TRUST" "$PQ_TRUST" 1048576 "trust.cbor"
        fi
        pq_stage_input_file "$OPT_PQ_OFFER" "$PQ_OFFER" 131072 "offer.cose"
        PQ_ACTIVE=1
        return 0
    fi

    if [ "$ipm_hard_detected" -eq 0 ] && [ "$ipm_soft_detected" -eq 0 ]; then
        return 0
    fi

    if [ "$TEST_SEAM" -eq 0 ] && [ -z "$ipm_locked_pkg_verifier" ]; then
        if [ "$ipm_pkg_rcpt_unusable" -eq 1 ] || [ "$ipm_pkg_records_journal" -eq 1 ] \
            || [ "$ipm_tree_rcpt_unusable" -eq 1 ] || [ "$ipm_recorded_jprefix_conflict" -eq 1 ] \
            || { [ "$ipm_tree_records_journal" -eq 1 ] && [ -z "$ipm_recorded_jprefix" ]; }; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        fi
    fi

    if [ "$ipm_hard_detected" -ne 0 ] && [ "$ipm_requires_prod_origin" -eq 1 ] && [ "$OPT_ORIGIN" != "https://updates.solstone.app" ]; then
        report_exit "refusal" "origin-invalid" "$(solstone_msg 329 "https://updates.solstone.app")"
    fi
    if [ -n "$PQ_DESKTOP" ]; then
        PQ_VERIFIER=$PQ_DESKTOP
    elif [ -n "$PQ_RECOVERED" ]; then
        PQ_VERIFIER="$PQ_RECOVERED"
    elif [ -n "$ipm_locked_pkg_verifier" ]; then
        PQ_VERIFIER="$ipm_locked_pkg_verifier"
    else
        PQ_VERIFIER=$(pq_find_installed_verifier "$ipm_recorded_jprefix" "$ipm_standalone_jprefix") \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
        if [ -n "$ipm_recorded_jprefix" ] && [ -n "$ipm_recorded_jlane" ] && [ "$ipm_recorded_jlane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 388 "$ipm_recorded_jprefix" "$ipm_recorded_jlane" "--lane" "$ipm_recorded_jlane")"
        elif [ -z "$ipm_recorded_jprefix" ] && [ -n "$ipm_standalone_jprefix" ] && [ -n "$ipm_standalone_lane" ] && [ "$ipm_standalone_lane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 388 "$ipm_standalone_jprefix" "$ipm_standalone_lane" "--lane" "$ipm_standalone_lane")"
        fi
    fi

    if [ "$ipm_hard_detected" -eq 0 ]; then
        ipm_cap=0
        pq_probe_verifier_capability "$PQ_VERIFIER" "$ipm_pkg_ver" || ipm_cap=$?
        case "$ipm_cap" in
            0) ;;
            1)
                PQ_VERIFIER=""
                return 0
                ;;
            *)
                report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
                ;;
        esac
        if [ "$ipm_requires_prod_origin" -eq 1 ] && [ "$OPT_ORIGIN" != "https://updates.solstone.app" ]; then
            report_exit "refusal" "origin-invalid" "$(solstone_msg 329 "https://updates.solstone.app")"
        fi
    fi

    pq_prepare_durable_state "$ipm_data_dir"

    PQ_TRUST="${SCRATCH_DIR}/pq-trust.cbor"
    PQ_OFFER="${SCRATCH_DIR}/pq-offer.cose"
    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/update-auth/v1/trust.cbor" "$PQ_TRUST" 1048576 "trust.cbor"
    chmod 0600 "$PQ_TRUST" 2>/dev/null || true
    pq_commit_durable_trust "$PQ_TRUST"
    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/update-auth/v1/solstone-linux-tree/${OPT_LANE}/offer.cose" "$PQ_OFFER" 131072 "offer.cose"
    chmod 0600 "$PQ_OFFER" 2>/dev/null || true
    PQ_ACTIVE=1
}

verify_pq_target() {
    [ "$PQ_ACTIVE" -eq 1 ] || return 0
    vpt_path="$1"
    vpt_file="$2"
    vpt_coord="${3:-}"
    case "$vpt_path" in
        ""|/*)
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$vpt_path")"
            ;;
    esac
    if [ -z "$PQ_VERIFIER" ] || [ ! -f "$PQ_VERIFIER" ] || [ ! -x "$PQ_VERIFIER" ] || ! pq_check_root_provenance "$PQ_VERIFIER"; then
        report_exit "refusal" "verifier-missing" "$(solstone_msg 190 "solstone")"
    fi
    if [ -L "$vpt_file" ] || [ ! -f "$vpt_file" ]; then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$vpt_path")"
    fi
    if [ -n "$PQ_STATE_DIR" ] && ! pq_check_state_tree_no_symlinks "$PQ_STATE_DIR" "${PQ_STATE_OWNER_UID:-}"; then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$vpt_path")"
    fi
    set -- update --verify-target \
        --trust "$PQ_TRUST" \
        --offer "$PQ_OFFER" \
        --lane "$OPT_LANE" \
        --arch "$HOST_ARCH" \
        --path "$vpt_path" \
        --file "$vpt_file"
    if [ -n "$vpt_coord" ]; then
        set -- "$@" --coordinate "$vpt_coord"
    fi
    if [ -n "$PQ_STATE_DIR" ]; then
        set -- "$@" --state-dir "$PQ_STATE_DIR"
    fi
    if ! "$PQ_VERIFIER" "$@" >/dev/null 2>&1; then
        report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$vpt_path")"
    fi
}

init_awk_parser() {
    cat <<'EOF_AWK' > "${SCRATCH_DIR}/parse_manifest.awk"
BEGIN {
    pos = 1
    depth = 0
    obj_count = 0
    fatal_exit = 0
}

function err(code, msg) {
    printf "ERROR:%s:%s\n", code, msg > "/dev/stderr"
    fatal_exit = 1
    exit_code = (code == "duplicate-key" ? 42 : 43)
    exit exit_code
}

function is_whitelisted(p) {
    if (schema_mode == "journal") {
        if (p ~ /^(product|version|target|files)$/) return 1
        if (p ~ /^files\.[A-Za-z0-9][A-Za-z0-9._-]*$/) return 1
        return 0
    }
    if (schema_mode == "desktop" || schema_mode == "tmux") return 1
    if (p ~ /(_is_list)$/) return 1
    # BEGIN GENERATED CATALOGUE KEYS
    if (p ~ /^(catalogue_revision|components|created_unix|installer|lane|minimum_installer_revision|platform_key_id|protocol_version|schema_version|source_commit|version)$/) return 1
    # END GENERATED CATALOGUE KEYS
    if (p ~ /^installer\.(filename|revision|sha256)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.(version|handler_contract_version|install_entrypoint|uninstall_service_entrypoint)$/) return 1
    if (p ~ /^components\.journal\.provenance$/) return 1
    if (p ~ /^components\.journal\.provenance\.(upgrade_epoch|state_reader_min|state_reader_max|retention_window)$/) return 1
    if (p ~ /^components\.journal\.provenance\.bootstrap$/) return 1
    if (p ~ /^components\.journal\.provenance\.bootstrap\.(url|sha256|contract_version)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.(filename|sha256|bytes|native_target|payload_build_id)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.executable$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.executable\.(name|sha256)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.executable\.version_command$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.executable\.version_command\.[0-9]+$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.package_identity$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.package_identity\.(name|version|arch)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.archive_inventory$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.archive_inventory\.[0-9]+$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.archive_inventory\.[0-9]+\.(path|kind|size|sha256|link_target)$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.authority$/) return 1
    if (p ~ /^components\.(journal|desktop|tmux)\.arches\.(x86_64|aarch64)\.(tree|deb|rpm)\.authority\.(type|verifier_id|manifest_sha256|signature_sha256|release_sha256|bootstrap_sha256|sums_sha256|target_json_sha256)$/) return 1
    return 0
}

function next_tok(   c, str_val, num_val, esc) {
    tok_had_escape = 0
    while (pos <= len) {
        c = substr(src, pos, 1)
        if (c == " " || c == "\t" || c == "\n" || c == "\r") { pos++; continue }
        if (c == "{" || c == "}" || c == "[" || c == "]" || c == ":" || c == ",") {
            pos++
            tok_type = c
            tok_val = c
            return
        }
        if (c == "\"") {
            pos++
            str_val = ""
            while (pos <= len) {
                c = substr(src, pos, 1)
                if (c == "\"") {
                    pos++
                    tok_type = "STRING"
                    tok_val = str_val
                    return
                }
                if (c == "\\") {
                    tok_had_escape = 1
                    pos++
                    esc = substr(src, pos, 1)
                    pos++
                    if (esc == "\"") str_val = str_val "\""
                    else if (esc == "\\") str_val = str_val "\\"
                    else if (esc == "/") str_val = str_val "/"
                    else if (esc == "n") str_val = str_val "\n"
                    else if (esc == "t") str_val = str_val "\t"
                    else str_val = str_val esc
                } else {
                    str_val = str_val c
                    pos++
                }
            }
            err("schema-invalid", "unterminated string")
        }
        num_val = ""
        while (pos <= len) {
            c = substr(src, pos, 1)
            if (c == " " || c == "\t" || c == "\n" || c == "\r" || c == "{" || c == "}" || c == "[" || c == "]" || c == ":" || c == ",") break
            num_val = num_val c
            pos++
        }
        if (num_val == "true" || num_val == "false") { tok_type = "BOOL"; tok_val = num_val; return }
        if (num_val == "null") { tok_type = "NULL"; tok_val = num_val; return }
        tok_type = "NUMBER"
        tok_val = num_val
        return
    }
    tok_type = "EOF"
    tok_val = ""
}

function write_val(path_str, val, value_type,   fpath, dpath, last_slash) {
    if (!is_whitelisted(path_str)) {
        err("schema-invalid", "unknown field: " path_str)
    }
    if (schema_mode == "platform") {
        if (path_str ~ /^(schema_version|protocol_version|catalogue_revision|created_unix|minimum_installer_revision)$/) {
            if (value_type != "NUMBER" || val !~ /^(0|[1-9][0-9]*)$/) err("schema-invalid", "platform identity field must be an integer: " path_str)
        } else if (path_str ~ /^(version|lane|platform_key_id|source_commit|components\.(journal|desktop|tmux)\.version)$/) {
            if (value_type != "STRING") err("schema-invalid", "platform identity field must be a string: " path_str)
        } else if (path_str == "installer") {
            err("schema-invalid", "installer must be an object")
        } else if (path_str == "installer.revision") {
            if (value_type != "NUMBER" || val !~ /^[1-9][0-9]*$/) err("schema-invalid", "installer revision must be an integer")
        } else if (path_str ~ /^installer\.(filename|sha256)$/) {
            if (value_type != "STRING") err("schema-invalid", "installer field must be a string: " path_str)
        }
    }
    if (schema_mode == "journal") {
        if (path_str == "files") err("schema-invalid", "files must be an object")
        if (value_type != "STRING") err("schema-invalid", "journal manifest values must be strings: " path_str)
    }
    if (schema_mode == "desktop") {
        if (path_str == "artifacts") err("schema-invalid", "desktop artifacts must be an array")
        if (path_str ~ /^artifacts\.[0-9]+$/) err("schema-invalid", "desktop artifact member must be an object")

        if (tok_had_escape && path_str ~ /^(schema_version|source_dirty|product|version|source_commit|cargo_lock_sha256|target\.kind|target\.triple|target\.profile|artifacts\.[0-9]+\.(path|sha256|bytes))$/) {
            err("schema-invalid", "escaped desktop security field: " path_str)
        }
        if (path_str == "schema_version") {
            if (value_type != "NUMBER" || val !~ /^(0|[1-9][0-9]*)$/) err("schema-invalid", "desktop schema_version must be an integer")
        } else if (path_str == "source_dirty") {
            if (value_type != "BOOL") err("schema-invalid", "desktop source_dirty must be boolean")
        } else if (path_str ~ /^(product|version|source_commit|cargo_lock_sha256|target\.kind|target\.triple|target\.profile)$/) {
            if (value_type != "STRING") err("schema-invalid", "desktop security field must be a string: " path_str)
        } else if (path_str ~ /^artifacts\.[0-9]+\.(path|sha256)$/) {
            if (value_type != "STRING") err("schema-invalid", "desktop artifact field must be a string: " path_str)
        } else if (path_str ~ /^artifacts\.[0-9]+\.bytes$/) {
            if (value_type != "NUMBER" || val !~ /^(0|[1-9][0-9]*)$/) err("schema-invalid", "desktop artifact bytes must be an integer")
        } else if (path_str != "artifacts/_is_list") {
            return
        }
    }
    if (schema_mode == "tmux") {
        if (path_str == "artifacts") err("schema-invalid", "tmux artifacts must be an array")
        if (path_str ~ /^artifacts\.[0-9]+$/) err("schema-invalid", "tmux artifact member must be an object")

        if (tok_had_escape && path_str ~ /^(schema_version|product_version|source_commit|rust_target|executable\.name|executable\.sha256|artifacts\.[0-9]+\.(name|sha256))$/) {
            err("schema-invalid", "escaped tmux security field: " path_str)
        }
        if (path_str == "schema_version") {
            if (value_type != "NUMBER" || val !~ /^(0|[1-9][0-9]*)$/) err("schema-invalid", "tmux schema_version must be an integer")
        } else if (path_str ~ /^(product_version|source_commit|rust_target|executable\.name|executable\.sha256)$/) {
            if (value_type != "STRING") err("schema-invalid", "tmux security field must be a string: " path_str)
        } else if (path_str ~ /^artifacts\.[0-9]+\.(name|sha256)$/) {
            if (value_type != "STRING") err("schema-invalid", "tmux artifact field must be a string: " path_str)
        } else if (path_str != "artifacts/_is_list") {
            return
        }
    }
    fpath = path_str
    gsub(/\./, "/", fpath)
    fpath = out_dir "/" fpath

    last_slash = 0
    for (i = length(fpath); i >= 1; i--) {
        if (substr(fpath, i, 1) == "/") {
            last_slash = i
            break
        }
    }
    if (last_slash > 0) {
        dpath = substr(fpath, 1, last_slash - 1)
        if (!(dpath in created_dirs)) {
            system("mkdir -p \"" dpath "\" 2>/dev/null")
            created_dirs[dpath] = 1
        }
    }
    printf "%s", val > fpath
    close(fpath)
}

function parse_value(cur_path,   key, arr_idx, obj_id, child_path) {
    if (tok_type == "STRING" || tok_type == "NUMBER" || tok_type == "BOOL" || tok_type == "NULL") {
        write_val(cur_path, tok_val, tok_type)
        next_tok()
        return
    }
    if (tok_type == "{") {
        if (schema_mode == "journal" && cur_path ~ /^files\./) err("schema-invalid", "file digest must be a string")
        next_tok()
        obj_id = ++obj_count
        if (tok_type == "}") {
            next_tok()
            return
        }
        while (1) {
            if (tok_type != "STRING") err("schema-invalid", "expected string key")
            key = tok_val
            if ((schema_mode == "desktop" || schema_mode == "tmux") && tok_had_escape) err("schema-invalid", "escaped native manifest key")
            if ((schema_mode == "desktop" || schema_mode == "tmux") && key !~ /^[A-Za-z_][A-Za-z0-9_]*$/) err("schema-invalid", "unsafe native manifest key: " key)
            if ((obj_id, key) in seen) err("duplicate-key", "duplicate key: " key)
            seen[obj_id, key] = 1

            child_path = (cur_path == "" ? key : cur_path "." key)
            if (!is_whitelisted(child_path)) err("schema-invalid", "unknown key: " child_path)

            next_tok()
            if (tok_type != ":") err("schema-invalid", "expected colon")
            next_tok()

            parse_value(child_path)

            if (tok_type == "}") {
                next_tok()
                break
            }
            if (tok_type != ",") err("schema-invalid", "expected comma")
            next_tok()
        }
        return
    }
    if (tok_type == "[") {
        if (schema_mode == "journal") err("schema-invalid", "arrays are not permitted in journal manifests")
        if ((schema_mode == "desktop" || schema_mode == "tmux") && cur_path ~ /^artifacts\.[0-9]+$/) err("schema-invalid", "native artifact member must be an object")
        next_tok()
        arr_idx = 0
        if (tok_type == "]") {
            write_val(cur_path "/_is_list", "0", "LIST")
            next_tok()
            return
        }
        while (1) {
            child_path = cur_path "." arr_idx
            parse_value(child_path)
            arr_idx++
            if (tok_type == "]") {
                write_val(cur_path "/_is_list", arr_idx, "LIST")
                next_tok()
                break
            }
            if (tok_type != ",") err("schema-invalid", "expected comma in array")
            next_tok()
        }
        return
    }
    err("schema-invalid", "unexpected token: " tok_type)
}

{
    src = (src == "" ? $0 : src "\n" $0)
}

END {
    if (fatal_exit) exit exit_code
    len = length(src)
    next_tok()
    parse_value("")
    if (tok_type != "EOF") err("schema-invalid", "extra data at end of JSON")
}
EOF_AWK

    cat <<'EOF_AWK' > "${SCRATCH_DIR}/parse_journal_release.awk"
function fail(msg) {
    print "ERROR:schema-invalid:" msg > "/dev/stderr"
    failed = 1
    exit 44
}
function allowed(k) {
    return k ~ /^(product|version|target|commit|lock_sha256|upgrade_epoch|retention_window|min_bootstrap_revision|bootstrap_contract_version|bootstrap_filename|state_reader_min|state_reader_max)$/
}
{
    line = $0
    if (line == "" || line ~ /\r/) fail("noncanonical release line")
    equals = index(line, "=")
    if (equals < 2 || index(substr(line, equals + 1), "=") != 0) fail("noncanonical release line")
    key = substr(line, 1, equals - 1)
    value = substr(line, equals + 1)
    if (!allowed(key) || value == "") fail("unknown or empty release field")
    if (seen[key]++) fail("duplicate release field: " key)
    printf "%s", value > (out_dir "/" key)
    close(out_dir "/" key)
}
END {
    if (failed) exit 44
    required = "product version target commit lock_sha256 upgrade_epoch retention_window min_bootstrap_revision bootstrap_contract_version bootstrap_filename state_reader_min state_reader_max"
    count = split(required, names, " ")
    for (i = 1; i <= count; i++) if (!seen[names[i]]) fail("missing release field: " names[i])
}
EOF_AWK

    cat <<'EOF_AWK' > "${SCRATCH_DIR}/parse_journal_sums.awk"
function fail(msg) {
    print "ERROR:schema-invalid:" msg > "/dev/stderr"
    failed = 1
    exit 45
}
{
    line = $0
    if (length(line) < 67 || substr(line, 65, 2) != "  ") fail("noncanonical checksum line")
    digest = substr(line, 1, 64)
    name = substr(line, 67)
    if (length(digest) != 64 || digest !~ /^[0-9a-f]+$/) fail("invalid checksum digest")
    if (name !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) fail("invalid checksum filename")
    if (seen[name]++) fail("duplicate checksum filename: " name)
}
END {
    if (failed) exit 45
    if (NR == 0) fail("empty checksum file")
}
EOF_AWK

    cat <<'EOF_AWK' > "${SCRATCH_DIR}/parse_tmux_sums.awk"
function fail(msg) {
    print "ERROR:schema-invalid:" msg > "/dev/stderr"
    failed = 1
    exit 46
}
{
    line = $0
    if (length(line) < 67 || substr(line, 65, 2) != "  ") fail("noncanonical checksum line")
    digest = substr(line, 1, 64)
    name = substr(line, 67)
    if (digest !~ /^[0-9a-f]+$/ || length(digest) != 64) fail("invalid checksum digest")
    if (name !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) fail("invalid checksum filename")
    if (seen[name]++) fail("duplicate checksum filename: " name)
}
END {
    if (failed) exit 46
    if (NR == 0) fail("empty checksum file")
}
EOF_AWK
}

journal_name_path() {
    printf '%s\n' "$1" | sed 's|\.|/|g'
}

read_plain_value() {
    cat "$1"
    printf x
}

preflight_journal_authority() {
    j_manifest_root="${SCRATCH_DIR}/journal-manifest"
    j_release_root="${SCRATCH_DIR}/journal-release"
    mkdir -p "$j_manifest_root" "$j_release_root"

    j_version=$(read_plain_value "${manifest_dir}/components/journal/version")
    j_version=${j_version%x}
    j_target="linux-${HOST_ARCH}"
    j_base="solstone-journal-${j_version}-${j_target}"
    j_manifest_name="${j_base}.manifest.json"
    j_signature_name="${j_manifest_name}.minisig"
    j_release_name="${j_base}.release"
    j_sums_name="${j_base}.sha256"
    j_origin="${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}"

    j_manifest_file="${SCRATCH_DIR}/${j_manifest_name}"
    j_signature_file="${SCRATCH_DIR}/${j_signature_name}"
    j_release_file="${SCRATCH_DIR}/${j_release_name}"
    j_sums_file="${SCRATCH_DIR}/${j_sums_name}"

    fetch_file_with_redirect_check "${j_origin}/${j_manifest_name}" "$j_manifest_file" 65536 "$(solstone_msg 236)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_manifest_name}" "$j_manifest_file"
    fetch_file_with_redirect_check "${j_origin}/${j_signature_name}" "$j_signature_file" 16384 "$(solstone_msg 240)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_signature_name}" "$j_signature_file"
    fetch_file_with_redirect_check "${j_origin}/${j_release_name}" "$j_release_file" 16384 "$(solstone_msg 246)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_release_name}" "$j_release_file"
    fetch_file_with_redirect_check "${j_origin}/${j_sums_name}" "$j_sums_file" 65536 "$(solstone_msg 219)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_sums_name}" "$j_sums_file"

    j_authority_root="${manifest_dir}/components/journal/arches/${HOST_ARCH}/${check_var}/authority"
    j_manifest_sha=$(read_plain_value "${j_authority_root}/manifest_sha256")
    j_manifest_sha=${j_manifest_sha%x}
    j_signature_sha=$(read_plain_value "${j_authority_root}/signature_sha256")
    j_signature_sha=${j_signature_sha%x}
    j_release_sha=$(read_plain_value "${j_authority_root}/release_sha256")
    j_release_sha=${j_release_sha%x}
    j_bootstrap_sha=$(read_plain_value "${j_authority_root}/bootstrap_sha256")
    j_bootstrap_sha=${j_bootstrap_sha%x}

    verify_sha256 "$j_manifest_file" "$j_manifest_sha"
    verify_sha256 "$j_signature_file" "$j_signature_sha"
    verify_sha256 "$j_release_file" "$j_release_sha"
    verify_minisign_signature "$j_manifest_file" "$j_signature_file" "$JOURNAL_PUBKEY"

    j_parse_err="${SCRATCH_DIR}/journal-manifest.err"
    if ! awk -v schema_mode=journal -v out_dir="$j_manifest_root" -f "${SCRATCH_DIR}/parse_manifest.awk" "$j_manifest_file" 2>"$j_parse_err"; then
        j_err=$(head -n 1 "$j_parse_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 237 "$j_err")"
    fi

    for j_required in product version target; do
        if [ ! -f "${j_manifest_root}/${j_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 238 "$j_required")"
        fi
    done
    j_product=$(read_plain_value "${j_manifest_root}/product")
    j_product=${j_product%x}
    j_native_version=$(read_plain_value "${j_manifest_root}/version")
    j_native_version=${j_native_version%x}
    j_native_target=$(read_plain_value "${j_manifest_root}/target")
    j_native_target=${j_native_target%x}
    if [ "$j_product" != "solstone-journal" ] || [ "$j_native_version" != "$j_version" ] || [ "$j_native_target" != "$j_target" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 235)"
    fi

    j_selected_name=$(read_plain_value "${manifest_dir}/components/journal/arches/${HOST_ARCH}/${check_var}/filename")
    j_selected_name=${j_selected_name%x}
    j_selected_sha=$(read_plain_value "${manifest_dir}/components/journal/arches/${HOST_ARCH}/${check_var}/sha256")
    j_selected_sha=${j_selected_sha%x}
    case "$check_var" in
        tree) j_expected_name="${j_base}.tar.gz" ;;
        deb) j_expected_name="${j_base}.deb" ;;
        rpm) j_expected_name="${j_base}.rpm" ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 249)" ;;
    esac
    if [ "$j_selected_name" != "$j_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 248)"
    fi
    j_bootstrap_url=$(read_plain_value "${manifest_dir}/components/journal/provenance/bootstrap/url")
    j_bootstrap_url=${j_bootstrap_url%x}
    j_bootstrap_name=${j_bootstrap_url##*/}

    for j_name in "$j_selected_name" "$j_release_name" "$j_sums_name" "$j_bootstrap_name"; do
        j_name_path=$(journal_name_path "$j_name")
        if [ ! -f "${j_manifest_root}/files/${j_name_path}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 239 "$j_name")"
        fi
    done
    j_selected_native_sha=$(read_plain_value "${j_manifest_root}/files/$(journal_name_path "$j_selected_name")")
    j_selected_native_sha=${j_selected_native_sha%x}
    j_release_native_sha=$(read_plain_value "${j_manifest_root}/files/$(journal_name_path "$j_release_name")")
    j_release_native_sha=${j_release_native_sha%x}
    j_sums_native_sha=$(read_plain_value "${j_manifest_root}/files/$(journal_name_path "$j_sums_name")")
    j_sums_native_sha=${j_sums_native_sha%x}
    j_bootstrap_native_sha=$(read_plain_value "${j_manifest_root}/files/$(journal_name_path "$j_bootstrap_name")")
    j_bootstrap_native_sha=${j_bootstrap_native_sha%x}

    if [ "$j_selected_native_sha" != "$j_selected_sha" ] || [ "$j_release_native_sha" != "$j_release_sha" ] || [ "$j_bootstrap_native_sha" != "$j_bootstrap_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 234)"
    fi
    verify_sha256 "$j_sums_file" "$j_sums_native_sha"

    j_sums_err="${SCRATCH_DIR}/journal-sums.err"
    if ! awk -f "${SCRATCH_DIR}/parse_journal_sums.awk" "$j_sums_file" 2>"$j_sums_err"; then
        j_err=$(head -n 1 "$j_sums_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 221 "$j_err")"
    fi
    for j_name in "$j_selected_name" "$j_release_name" "$j_bootstrap_name"; do
        j_sum_value=$(awk -v wanted="$j_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
        if [ -z "$j_sum_value" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 222 "$j_name")"
        fi
    done
    j_selected_sum_sha=$(awk -v wanted="$j_selected_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
    j_release_sum_sha=$(awk -v wanted="$j_release_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
    j_bootstrap_sum_sha=$(awk -v wanted="$j_bootstrap_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
    if [ "$j_selected_sum_sha" != "$j_selected_sha" ] || [ "$j_release_sum_sha" != "$j_release_sha" ] || [ "$j_bootstrap_sum_sha" != "$j_bootstrap_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 220)"
    fi

    j_release_err="${SCRATCH_DIR}/journal-release.err"
    if ! awk -v out_dir="$j_release_root" -f "${SCRATCH_DIR}/parse_journal_release.awk" "$j_release_file" 2>"$j_release_err"; then
        j_err=$(head -n 1 "$j_release_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 247 "$j_err")"
    fi
    j_release_product=$(read_plain_value "${j_release_root}/product")
    j_release_product=${j_release_product%x}
    j_release_version=$(read_plain_value "${j_release_root}/version")
    j_release_version=${j_release_version%x}
    j_release_target=$(read_plain_value "${j_release_root}/target")
    j_release_target=${j_release_target%x}
    j_release_bootstrap=$(read_plain_value "${j_release_root}/bootstrap_filename")
    j_release_bootstrap=${j_release_bootstrap%x}
    if [ "$j_release_product" != "solstone-journal" ] || [ "$j_release_version" != "$j_version" ] || [ "$j_release_target" != "$j_target" ] || [ "$j_release_bootstrap" != "$j_bootstrap_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 244)"
    fi

    j_release_commit=$(read_plain_value "${j_release_root}/commit")
    j_release_commit=${j_release_commit%x}
    j_release_lock=$(read_plain_value "${j_release_root}/lock_sha256")
    j_release_lock=${j_release_lock%x}
    case "$j_release_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 242)" ;;
    esac
    if [ "${#j_release_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 242)"
    fi
    case "$j_release_lock" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 245)" ;;
    esac
    if [ "${#j_release_lock}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 245)"
    fi

    for j_field in upgrade_epoch retention_window bootstrap_contract_version state_reader_min state_reader_max; do
        j_release_value=$(read_plain_value "${j_release_root}/${j_field}")
        j_release_value=${j_release_value%x}
        if [ "$j_field" = "bootstrap_contract_version" ]; then
            j_platform_path="${manifest_dir}/components/journal/provenance/bootstrap/contract_version"
        else
            j_platform_path="${manifest_dir}/components/journal/provenance/${j_field}"
        fi
        j_platform_value=$(read_plain_value "$j_platform_path")
        j_platform_value=${j_platform_value%x}
        if [ "$j_release_value" != "$j_platform_value" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 243 "$j_field")"
        fi
    done
    j_min_bootstrap=$(read_plain_value "${j_release_root}/min_bootstrap_revision")
    j_min_bootstrap=${j_min_bootstrap%x}
    case "$j_min_bootstrap" in
        ""|0|0*|*[!0123456789]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 233)" ;;
    esac
    if [ "${#j_min_bootstrap}" -gt 20 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 233)"
    fi
}

preflight_desktop_authority() {
    d_manifest_root="${SCRATCH_DIR}/desktop-manifest"
    mkdir -p "$d_manifest_root"

    d_version=$(read_plain_value "${manifest_dir}/components/desktop/version")
    d_version=${d_version%x}
    case "$HOST_ARCH" in
        x86_64)
            d_rust_target="x86_64-unknown-linux-gnu"
            d_deb_arch="amd64"
            d_rpm_arch="x86_64"
            ;;
        aarch64)
            d_rust_target="aarch64-unknown-linux-gnu"
            d_deb_arch="arm64"
            d_rpm_arch="aarch64"
            ;;
        *) report_exit "refusal" "unsupported-arch" "$(solstone_msg 473 "$HOST_ARCH")" ;;
    esac
    d_base="solstone-linux-${d_version}-linux-${HOST_ARCH}"
    d_manifest_name="${d_base}.rust-release-manifest.json"
    d_signature_name="${d_manifest_name}.minisig"
    d_origin="${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}"
    d_manifest_file="${SCRATCH_DIR}/${d_manifest_name}"
    d_signature_file="${SCRATCH_DIR}/${d_signature_name}"

    fetch_file_with_redirect_check "${d_origin}/${d_manifest_name}" "$d_manifest_file" 65536 "$(solstone_msg 129)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${d_manifest_name}" "$d_manifest_file"
    fetch_file_with_redirect_check "${d_origin}/${d_signature_name}" "$d_signature_file" 16384 "$(solstone_msg 135)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${d_signature_name}" "$d_signature_file"

    d_authority_root="${manifest_dir}/components/desktop/arches/${HOST_ARCH}/${check_var}/authority"
    d_manifest_sha=$(read_plain_value "${d_authority_root}/manifest_sha256")
    d_manifest_sha=${d_manifest_sha%x}
    d_signature_sha=$(read_plain_value "${d_authority_root}/signature_sha256")
    d_signature_sha=${d_signature_sha%x}

    verify_sha256 "$d_manifest_file" "$d_manifest_sha"
    verify_sha256 "$d_signature_file" "$d_signature_sha"
    verify_minisign_signature "$d_manifest_file" "$d_signature_file" "$DESKTOP_PUBKEY"

    d_parse_err="${SCRATCH_DIR}/desktop-manifest.err"
    if ! awk -v schema_mode=desktop -v out_dir="$d_manifest_root" -f "${SCRATCH_DIR}/parse_manifest.awk" "$d_manifest_file" 2>"$d_parse_err"; then
        d_err=$(head -n 1 "$d_parse_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 131 "$d_err")"
    fi

    for d_required in schema_version product version source_commit source_dirty cargo_lock_sha256 target/kind target/triple target/profile artifacts/_is_list; do
        if [ ! -f "${d_manifest_root}/${d_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 132 "$d_required")"
        fi
    done

    d_schema=$(read_plain_value "${d_manifest_root}/schema_version")
    d_schema=${d_schema%x}
    if [ "$d_schema" != "1" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 134 "schema_version")"
    fi
    d_product=$(read_plain_value "${d_manifest_root}/product")
    d_product=${d_product%x}
    d_native_version=$(read_plain_value "${d_manifest_root}/version")
    d_native_version=${d_native_version%x}
    d_source_dirty=$(read_plain_value "${d_manifest_root}/source_dirty")
    d_source_dirty=${d_source_dirty%x}
    d_target_kind=$(read_plain_value "${d_manifest_root}/target/kind")
    d_target_kind=${d_target_kind%x}
    d_target_triple=$(read_plain_value "${d_manifest_root}/target/triple")
    d_target_triple=${d_target_triple%x}
    d_target_profile=$(read_plain_value "${d_manifest_root}/target/profile")
    d_target_profile=${d_target_profile%x}
    if [ "$d_product" != "solstone-linux" ] || [ "$d_native_version" != "$d_version" ] || [ "$d_source_dirty" != "false" ] || [ "$d_target_kind" != "compiled" ] || [ "$d_target_triple" != "$d_rust_target" ] || [ "$d_target_profile" != "release" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 128)"
    fi

    d_source_commit=$(read_plain_value "${d_manifest_root}/source_commit")
    d_source_commit=${d_source_commit%x}
    d_lock_sha=$(read_plain_value "${d_manifest_root}/cargo_lock_sha256")
    d_lock_sha=${d_lock_sha%x}
    case "$d_source_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 140)" ;;
    esac
    if [ "${#d_source_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 140)"
    fi
    case "$d_lock_sha" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 126)" ;;
    esac
    if [ "${#d_lock_sha}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 126)"
    fi

    d_selected_name=$(read_plain_value "${manifest_dir}/components/desktop/arches/${HOST_ARCH}/${check_var}/filename")
    d_selected_name=${d_selected_name%x}
    d_selected_sha=$(read_plain_value "${manifest_dir}/components/desktop/arches/${HOST_ARCH}/${check_var}/sha256")
    d_selected_sha=${d_selected_sha%x}
    d_selected_bytes=$(read_plain_value "${manifest_dir}/components/desktop/arches/${HOST_ARCH}/${check_var}/bytes")
    d_selected_bytes=${d_selected_bytes%x}
    case "$check_var" in
        tree) d_expected_name="${d_base}.tar.gz" ;;
        deb) d_expected_name="solstone-linux_${d_version}-1_${d_deb_arch}.deb" ;;
        rpm) d_expected_name="solstone-linux-${d_version}-1.${d_rpm_arch}.rpm" ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 138)" ;;
    esac
    if [ "$d_selected_name" != "$d_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 137)"
    fi

    d_artifact_count=$(read_plain_value "${d_manifest_root}/artifacts/_is_list")
    d_artifact_count=${d_artifact_count%x}
    case "$d_artifact_count" in
        ""|*[!0123456789]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 123)" ;;
    esac
    d_index=0
    d_selected_matches=0
    while [ "$d_index" -lt "$d_artifact_count" ]; do
        d_item_root="${d_manifest_root}/artifacts/${d_index}"
        for d_field in path sha256 bytes; do
            if [ ! -f "${d_item_root}/${d_field}" ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 122 "$d_field")"
            fi
        done
        d_item_name=$(read_plain_value "${d_item_root}/path")
        d_item_name=${d_item_name%x}
        d_item_sha=$(read_plain_value "${d_item_root}/sha256")
        d_item_sha=${d_item_sha%x}
        d_item_bytes=$(read_plain_value "${d_item_root}/bytes")
        d_item_bytes=${d_item_bytes%x}
        case "$d_item_sha" in
            *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 121)" ;;
        esac
        if [ "${#d_item_sha}" -ne 64 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 121)"
        fi
        if [ "$d_item_name" = "$d_selected_name" ]; then
            if [ "$d_selected_matches" -ne 0 ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 130)"
            fi
            d_selected_matches=$((d_selected_matches + 1))
            if [ "$d_item_sha" != "$d_selected_sha" ] || [ "$d_item_bytes" != "$d_selected_bytes" ]; then
                report_exit "refusal" "release-coherence" "$(solstone_msg 127)"
            fi
        fi
        d_index=$((d_index + 1))
    done
    if [ "$d_selected_matches" -eq 0 ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 133)"
    fi
}

preflight_tmux_authority() {
    t_target_root="${SCRATCH_DIR}/tmux-target"
    mkdir -p "$t_target_root"

    t_version=$(read_plain_value "${manifest_dir}/components/tmux/version")
    t_version=${t_version%x}
    case "$HOST_ARCH" in
        x86_64)
            t_rust_target="x86_64-unknown-linux-musl"
            t_deb_arch="amd64"
            t_rpm_arch="x86_64"
            ;;
        aarch64)
            t_rust_target="aarch64-unknown-linux-musl"
            t_deb_arch="arm64"
            t_rpm_arch="aarch64"
            ;;
        *) report_exit "refusal" "unsupported-arch" "$(solstone_msg 474 "$HOST_ARCH")" ;;
    esac
    t_target_name="solstone-tmux-${t_version}-${t_rust_target}.target.json"
    t_origin="${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}"
    t_sums_file="${SCRATCH_DIR}/SHA256SUMS"
    t_signature_file="${SCRATCH_DIR}/SHA256SUMS.minisig"
    t_target_file="${SCRATCH_DIR}/${t_target_name}"

    fetch_file_with_redirect_check "${t_origin}/SHA256SUMS" "$t_sums_file" 65536 "$(solstone_msg 428)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/SHA256SUMS" "$t_sums_file"
    fetch_file_with_redirect_check "${t_origin}/SHA256SUMS.minisig" "$t_signature_file" 16384 "$(solstone_msg 431)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/SHA256SUMS.minisig" "$t_signature_file"
    fetch_file_with_redirect_check "${t_origin}/${t_target_name}" "$t_target_file" 65536 "$(solstone_msg 441)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${t_target_name}" "$t_target_file"

    t_authority_root="${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/authority"
    t_sums_sha=$(read_plain_value "${t_authority_root}/sums_sha256")
    t_sums_sha=${t_sums_sha%x}
    t_signature_sha=$(read_plain_value "${t_authority_root}/signature_sha256")
    t_signature_sha=${t_signature_sha%x}
    t_target_sha=$(read_plain_value "${t_authority_root}/target_json_sha256")
    t_target_sha=${t_target_sha%x}

    verify_sha256 "$t_sums_file" "$t_sums_sha"
    verify_sha256 "$t_signature_file" "$t_signature_sha"
    verify_sha256 "$t_target_file" "$t_target_sha"
    verify_minisign_signature "$t_sums_file" "$t_signature_file" "$TMUX_PUBKEY"

    t_sums_err="${SCRATCH_DIR}/tmux-sums.err"
    if ! awk -f "${SCRATCH_DIR}/parse_tmux_sums.awk" "$t_sums_file" 2>"$t_sums_err"; then
        t_err=$(head -n 1 "$t_sums_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 429 "$t_err")"
    fi

    t_target_sum=$(awk -v wanted="$t_target_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$t_sums_file")
    if [ -z "$t_target_sum" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 430 "$t_target_name")"
    fi
    if [ "$t_target_sum" != "$t_target_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 443)"
    fi

    t_parse_err="${SCRATCH_DIR}/tmux-target.err"
    if ! awk -v schema_mode=tmux -v out_dir="$t_target_root" -f "${SCRATCH_DIR}/parse_manifest.awk" "$t_target_file" 2>"$t_parse_err"; then
        t_err=$(head -n 1 "$t_parse_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 444 "$t_err")"
    fi
    for t_required in schema_version product_version source_commit rust_target executable/name executable/sha256 artifacts/_is_list; do
        if [ ! -f "${t_target_root}/${t_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 445 "$t_required")"
        fi
    done

    t_schema=$(read_plain_value "${t_target_root}/schema_version")
    t_schema=${t_schema%x}
    if [ "$t_schema" != "1" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 447 "schema_version")"
    fi
    t_native_version=$(read_plain_value "${t_target_root}/product_version")
    t_native_version=${t_native_version%x}
    t_native_target=$(read_plain_value "${t_target_root}/rust_target")
    t_native_target=${t_native_target%x}
    if [ "$t_native_version" != "$t_version" ] || [ "$t_native_target" != "$t_rust_target" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 434)"
    fi

    t_source_commit=$(read_plain_value "${t_target_root}/source_commit")
    t_source_commit=${t_source_commit%x}
    case "$t_source_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 439)" ;;
    esac
    if [ "${#t_source_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 439)"
    fi

    t_selected_name=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/filename")
    t_selected_name=${t_selected_name%x}
    t_selected_sha=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/sha256")
    t_selected_sha=${t_selected_sha%x}
    case "$check_var" in
        tree) t_expected_name="solstone-tmux-${t_version}-${HOST_ARCH}-linux.tar.gz" ;;
        deb) t_expected_name="solstone-tmux_${t_version}_${t_deb_arch}.deb" ;;
        rpm) t_expected_name="solstone-tmux-${t_version}-1.${t_rpm_arch}.rpm" ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 437)" ;;
    esac
    if [ "$t_selected_name" != "$t_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 436)"
    fi
    t_selected_sum=$(awk -v wanted="$t_selected_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$t_sums_file")
    if [ -z "$t_selected_sum" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 430 "$t_selected_name")"
    fi
    if [ "$t_selected_sum" != "$t_selected_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 435)"
    fi

    t_exec_name=$(read_plain_value "${t_target_root}/executable/name")
    t_exec_name=${t_exec_name%x}
    t_exec_sha=$(read_plain_value "${t_target_root}/executable/sha256")
    t_exec_sha=${t_exec_sha%x}
    t_platform_exec_name=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/executable/name")
    t_platform_exec_name=${t_platform_exec_name%x}
    t_platform_exec_sha=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/executable/sha256")
    t_platform_exec_sha=${t_platform_exec_sha%x}
    case "$t_exec_sha" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 432)" ;;
    esac
    if [ "${#t_exec_sha}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 432)"
    fi
    if [ "$t_exec_name" != "solstone-tmux" ] || [ "$t_exec_name" != "$t_platform_exec_name" ] \
        || { [ "$check_var" = tree ] && [ "$t_exec_sha" != "$t_platform_exec_sha" ]; }; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 433)"
    fi

    t_artifact_count=$(read_plain_value "${t_target_root}/artifacts/_is_list")
    t_artifact_count=${t_artifact_count%x}
    case "$t_artifact_count" in
        ""|*[!0123456789]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 427)" ;;
    esac
    t_index=0
    t_selected_matches=0
    while [ "$t_index" -lt "$t_artifact_count" ]; do
        t_item_root="${t_target_root}/artifacts/${t_index}"
        for t_field in name sha256; do
            if [ ! -f "${t_item_root}/${t_field}" ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 426 "$t_field")"
            fi
        done
        t_item_name=$(read_plain_value "${t_item_root}/name")
        t_item_name=${t_item_name%x}
        t_item_sha=$(read_plain_value "${t_item_root}/sha256")
        t_item_sha=${t_item_sha%x}
        case "$t_item_sha" in
            *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 425)" ;;
        esac
        if [ "${#t_item_sha}" -ne 64 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 425)"
        fi
        if [ "$t_item_name" = "$t_selected_name" ]; then
            if [ "$t_selected_matches" -ne 0 ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 442)"
            fi
            t_selected_matches=$((t_selected_matches + 1))
            if [ "$t_item_sha" != "$t_selected_sha" ]; then
                report_exit "refusal" "release-coherence" "$(solstone_msg 440)"
            fi
        fi
        t_index=$((t_index + 1))
    done
    if [ "$t_selected_matches" -eq 0 ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 446)"
    fi
}

acquire_installer_locks() {
    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        return 0
    fi

    if ! command -v flock >/dev/null 2>&1; then
        refuse_missing_prerequisite "lock-tool-missing" one flock util-linux "$(solstone_msg 201)"
    fi

    if [ -n "$TREE_SELECTED_COMPONENTS" ] \
        || { [ -n "$TMUX_OLD_ROUTE" ] && [ -e "$(tree_receipt_path)" ]; }; then
        mkdir -p "$OPT_PREFIX" 2>/dev/null || true
        t_lock_file="${OPT_PREFIX}/.solstone-platform.lock"
        exec 8>>"$t_lock_file"
        if ! flock -n 8; then
            report_exit "refusal" "tree-locked" "$(solstone_msg 24 "$OPT_PREFIX")"
        fi
    fi
}

tmux_available() {
    if [ "$TEST_SEAM" -eq 1 ]; then
        [ "${SOLSTONE_TEST_TMUX_PRESENT:-1}" = 1 ]
        return
    fi
    command -v tmux >/dev/null 2>&1
}

interactive_selection_menu() {
    if [ "${catalogue_has_tmux:-1}" -eq 0 ]; then
        if [ "$OPT_NON_INTERACTIVE" -eq 1 ] || [ "$OPT_JSON" -eq 1 ]; then
            report_exit refusal no-selection "$(solstone_msg 34 "--components" "journal" "cli" "desktop" "all" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal")"
        fi

        if ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
            report_exit refusal no-selection "$(solstone_msg 34 "--components" "journal" "cli" "desktop" "all" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal")"
        fi

        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 357 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 1 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 5 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 8 > /dev/tty)
        ism_tries=0
        while :; do
            (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 348 "Enter" > /dev/tty)
            read -r choice < /dev/tty \
                || report_exit "refusal" "invalid-selection" "$(solstone_msg 286 "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop")"
            case "$choice" in
                1) OPT_COMPONENTS="all"; return 0 ;;
                ""|2) OPT_COMPONENTS="journal"; return 0 ;;
                3) OPT_COMPONENTS="desktop"; return 0 ;;
            esac
            ism_tries=$((ism_tries + 1))
            [ "$ism_tries" -lt 3 ] \
                || report_exit "refusal" "invalid-selection" "$(solstone_msg 192 "$choice" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop")"
            (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 199 "$choice" > /dev/tty)
        done
        return 0
    fi

    if [ "$OPT_NON_INTERACTIVE" -eq 1 ] || [ "$OPT_JSON" -eq 1 ]; then
        report_exit refusal no-selection "$(solstone_msg 33 "--components" "journal" "cli" "desktop" "tmux" "all" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal")"
    fi

    if ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
        report_exit refusal no-selection "$(solstone_msg 33 "--components" "journal" "cli" "desktop" "tmux" "all" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal")"
    fi

    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 357 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 2 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 5 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 6 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 9 > /dev/tty)
    ism_tries=0
    while :; do
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 349 "Enter" > /dev/tty)
        read -r choice < /dev/tty \
            || report_exit "refusal" "invalid-selection" "$(solstone_msg 286 "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop, tmux")"
        case "$choice" in
            1) OPT_COMPONENTS="all"; return 0 ;;
            ""|2) OPT_COMPONENTS="journal"; return 0 ;;
            3) OPT_COMPONENTS="desktop"; return 0 ;;
            4) OPT_COMPONENTS="tmux"; return 0 ;;
        esac
        ism_tries=$((ism_tries + 1))
        [ "$ism_tries" -lt 3 ] \
            || report_exit "refusal" "invalid-selection" "$(solstone_msg 192 "$choice" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop, tmux")"
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 199 "$choice" > /dev/tty)
    done
}

receipt_value() {
    rv_file="$1"
    rv_section="$2"
    rv_key="$3"
    awk -v wanted="[$rv_section]" -v key="$rv_key" '
        /^\[/ {
            active = ($0 == wanted)
            if (active) sections++
            next
        }
        active && index($0, key "=") == 1 {
            count++
            value = substr($0, length(key) + 2)
        }
        END {
            if (sections != 1 || count != 1) exit 1
            print value
        }
    ' "$rv_file"
}

append_receipt_section() {
    ars_file="$1"
    ars_section="$2"
    ars_output="$3"
    awk -v wanted="[$ars_section]" '
        /^\[/ {
            if (active && $0 != wanted) exit
            active = ($0 == wanted)
        }
        active { print }
    ' "$ars_file" >> "$ars_output"
}

component_selected() {
    cs_wanted="$1"
    for cs_component in $SELECTED_COMPONENTS; do
        [ "$cs_component" = "$cs_wanted" ] && return 0
    done
    return 1
}

package_protocol_failure() {
    ppf_output="$1"
    ppf_fallback="$2"
    ppf_message="$3"
    case "$ppf_output" in
        ERROR:archive-missing\ *|ERROR:archive-unparseable\ *)
            ppf_code=${ppf_output#ERROR:}
            ppf_detail=${ppf_code#* }
            ppf_code=${ppf_code%% *}
            report_exit "refusal" "$ppf_code" "$ppf_message: $ppf_detail"
            ;;
        ERROR:*) report_exit "refusal" "${ppf_output#ERROR:}" "$ppf_message" ;;
        *) report_exit "refusal" "$ppf_fallback" "$ppf_message" ;;
    esac
}

verify_pkg_helper_integrity() {
    vphi_uid=$(id -u 2>/dev/null || echo 1000)
    if [ "$TEST_SEAM" -eq 1 ] && [ "$vphi_uid" -ne 0 ] && [ -n "${SOLSTONE_HELPER:-}" ]; then
        [ -f "$helper_bin" ] || return 1
        return 0
    fi
    [ -n "${helper_bin:-}" ] && [ ! -L "$helper_bin" ] && [ -f "$helper_bin" ] || return 1
    [ -n "${EMBEDDED_PKG_HELPER_SHA256:-}" ] || return 1
    vphi_actual=$(digest_file "$helper_bin" 2>/dev/null || true)
    [ "$vphi_actual" = "$EMBEDDED_PKG_HELPER_SHA256" ]
}

run_pkg_helper() {
    rph_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
    if [ "$TEST_SEAM" -eq 1 ] && [ "$rph_uid" -ne 0 ] && [ -n "${SOLSTONE_HELPER:-}" ]; then
        if [ ! -f "$helper_bin" ]; then
            printf 'ERROR:helper-missing\n'
            return 1
        fi
        $sudo_prefix "$helper_bin" $helper_flags
        return $?
    fi
    if [ -z "${helper_bin:-}" ] || [ -z "${EMBEDDED_PKG_HELPER_SHA256:-}" ]; then
        printf 'ERROR:helper-missing\n'
        return 1
    fi
    $sudo_prefix /bin/sh -c '
        umask 077
        src="$1"
        expected="$2"
        shift 2
        euid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
        fail() {
            [ -z "${tmp:-}" ] || rm -f -- "$tmp" 2>/dev/null || true
            printf "ERROR:helper-missing\n"
            exit 1
        }
        tmp=""
        if [ "$euid" -eq 0 ]; then
            PATH="/usr/sbin:/usr/bin:/sbin:/bin"
            export PATH
            for d in /var /var/cache; do
                [ ! -L "$d" ] && [ -d "$d" ] || fail
                du=$(stat -c "%u" "$d" 2>/dev/null || echo "")
                dm=$(stat -c "%a" "$d" 2>/dev/null || echo "")
                [ "$du" = "0" ] && [ -n "$dm" ] || fail
                [ $(( 0${dm} & 0022 )) -eq 0 ] || fail
            done
            if [ -L /var/cache/solstone ]; then
                fail
            elif [ ! -e /var/cache/solstone ]; then
                mkdir /var/cache/solstone 2>/dev/null || fail
                chmod 0711 /var/cache/solstone 2>/dev/null || fail
            fi
            [ ! -L /var/cache/solstone ] && [ -d /var/cache/solstone ] || fail
            su=$(stat -c "%u" /var/cache/solstone 2>/dev/null || echo "")
            sm=$(stat -c "%a" /var/cache/solstone 2>/dev/null || echo "")
            [ "$su" = "0" ] && [ -n "$sm" ] && [ $(( 0${sm} & 0022 )) -eq 0 ] || fail
            tmp=$(mktemp /var/cache/solstone/.helper.XXXXXXXXXX 2>/dev/null) || fail
        else
            base="${TMPDIR:-/var/tmp}"
            tmp=$(mktemp "${base}/.solstone-helper.XXXXXXXXXX" 2>/dev/null) || fail
        fi
        dd if="$src" of="$tmp" bs=65536 count=16 iflag=nonblock,nofollow,fullblock status=none 2>/dev/null || fail
        st=$(stat -c "%u %h %a" "$tmp" 2>/dev/null || echo "")
        [ "$st" = "${euid} 1 600" ] || fail
        sum=$(sha256sum -- "$tmp" 2>/dev/null | awk "{print \$1}")
        [ -n "$sum" ] && [ "$sum" = "$expected" ] || fail
        exec 3<"$tmp" || fail
        rm -f -- "$tmp" 2>/dev/null || fail
        tmp=""
        exec /bin/sh /proc/self/fd/3 "$@"
    ' solstone-pkg-helper "$helper_bin" "$EMBEDDED_PKG_HELPER_SHA256" $helper_flags
}

init_package_helper() {
    [ "$PACKAGE_HELPER_READY" -eq 0 ] || return 0
    iph_uid=$(PATH="/usr/sbin:/usr/bin:/sbin:/bin" id -u 2>/dev/null || echo 0)
    if [ "$TEST_SEAM" -eq 1 ] && [ "$iph_uid" -ne 0 ] && [ -n "${SOLSTONE_HELPER:-}" ]; then
        helper_bin="$SOLSTONE_HELPER"
    else
        helper_bin="${BUNDLED_RUNTIME}/helpers/solstone-pkg-helper.sh"
    fi
    verify_pkg_helper_integrity || report_exit "refusal" "helper-missing" "$(solstone_msg 306 "$helper_bin")"

    helper_flags=""
    EXPECTED_STAGE_DIR="/var/cache/solstone/pkg-stage"
    if [ "$TEST_SEAM" -eq 1 ] && [ "$iph_uid" -ne 0 ]; then
        [ -n "${SOLSTONE_LOCK_DIR:-}" ] && helper_flags="$helper_flags --lock-dir $SOLSTONE_LOCK_DIR"
        [ -n "${SOLSTONE_ETC_ROOT:-}" ] && helper_flags="$helper_flags --etc-root $SOLSTONE_ETC_ROOT"
        if [ -n "${SOLSTONE_STAGE_DIR:-}" ]; then
            EXPECTED_STAGE_DIR="$SOLSTONE_STAGE_DIR"
            helper_flags="$helper_flags --stage-dir $SOLSTONE_STAGE_DIR"
        elif [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ] || [ -n "${SOLSTONE_LOCK_DIR:-}" ] || [ -n "${SOLSTONE_ETC_ROOT:-}" ]; then
            iph_stage_base="${SOLSTONE_LOCK_DIR:-${SOLSTONE_FAKE_PKG_DB:-$SOLSTONE_ETC_ROOT}}"
            EXPECTED_STAGE_DIR="${iph_stage_base}/.pkg-stage"
            helper_flags="$helper_flags --stage-dir $EXPECTED_STAGE_DIR"
        fi
        [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ] && helper_flags="$helper_flags --fake-pkg-db $SOLSTONE_FAKE_PKG_DB"
        [ -n "${SOLSTONE_FAKE_ROOT:-}" ] && helper_flags="$helper_flags --fake-root $SOLSTONE_FAKE_ROOT"
        [ -n "${SOLSTONE_FAKE_JOURNAL_LAUNCHER:-}" ] && helper_flags="$helper_flags --fake-journal-launcher $SOLSTONE_FAKE_JOURNAL_LAUNCHER"
    fi

    sudo_prefix=""
    if [ "$iph_uid" -ne 0 ]; then
        command -v sudo >/dev/null 2>&1 || report_exit refusal privilege-required "$(solstone_msg 309 "sudo")"
        if [ "$OPT_NON_INTERACTIVE" -eq 0 ] && [ "$OPT_JSON" -eq 0 ] && [ -t 0 ]; then
            sudo -v || report_exit refusal privilege-required "$(solstone_msg 370 "sudo")"
        fi
        sudo_prefix="sudo -n "
    fi
    if ! ping_res=$(printf "PING\n" | run_pkg_helper 2>/dev/null); then
        package_protocol_failure "$ping_res" "privilege-required" "$(solstone_msg 308 "sudo" "sudo -v")"
    fi
    [ "$ping_res" = "PONG" ] || package_protocol_failure "$ping_res" "privilege-required" "$(solstone_msg 305)"
    if ! sweep_res=$(printf "SWEEP_PKG_STAGE %s\n" "$$" | run_pkg_helper 2>/dev/null); then
        case "$sweep_res" in
            ERROR:*)
                package_protocol_failure "$sweep_res" "package-install-failed" "$(solstone_msg 305)"
                ;;
        esac
    fi
    PACKAGE_HELPER_READY=1
}

package_read_receipt() {
    PACKAGE_RECEIPT_FILE="${SCRATCH_DIR}/package-receipt.conf"
    : > "$PACKAGE_RECEIPT_FILE" || report_exit "refusal" "receipt-read-failed" "$(solstone_msg 103)"
    if ! printf "READ_ETC_RECEIPT\n" | run_pkg_helper > "$PACKAGE_RECEIPT_FILE"; then
        package_read_error=$(sed -n '1p' "$PACKAGE_RECEIPT_FILE")
        package_protocol_failure "$package_read_error" "receipt-read-failed" "$(solstone_msg 79)"
    fi
}

package_load_section() {
    pls_file="$1"
    pls_component="$2"
    pls_section="component:${pls_component}"
    if ! PLS_PHASE=$(receipt_value "$pls_file" "$pls_section" phase 2>/dev/null) \
        || ! PLS_STATUS=$(receipt_value "$pls_file" "$pls_section" status 2>/dev/null) \
        || ! PLS_ROLE=$(receipt_value "$pls_file" "$pls_section" role 2>/dev/null) \
        || ! PLS_ROUTE=$(receipt_value "$pls_file" "$pls_section" route 2>/dev/null) \
        || ! PLS_POLICY=$(receipt_value "$pls_file" "$pls_section" service_policy 2>/dev/null) \
        || ! PLS_NAME=$(receipt_value "$pls_file" "$pls_section" package_name 2>/dev/null) \
        || ! PLS_VERSION=$(receipt_value "$pls_file" "$pls_section" package_version 2>/dev/null) \
        || ! PLS_ARCH=$(receipt_value "$pls_file" "$pls_section" package_arch 2>/dev/null) \
        || ! PLS_SHA=$(receipt_value "$pls_file" "$pls_section" artifact_sha256 2>/dev/null) \
        || ! PLS_BUILD=$(receipt_value "$pls_file" "$pls_section" payload_build_id 2>/dev/null); then
        return 1
    fi
    case "$PLS_PHASE:$PLS_STATUS" in
        intended:intended|payload:payload|complete:installed) ;;
        *) return 1 ;;
    esac
    case "$PLS_ROLE:$PLS_ROUTE:$PLS_POLICY" in
        journal:deb:start|journal:deb:skip-service|journal:rpm:start|journal:rpm:skip-service|cli:deb:start|cli:deb:skip-service|cli:rpm:start|cli:rpm:skip-service|desktop:deb:start|desktop:deb:skip-service|desktop:rpm:start|desktop:rpm:skip-service|tmux:deb:start|tmux:deb:skip-service|tmux:rpm:start|tmux:rpm:skip-service) ;;
        *) return 1 ;;
    esac
    [ "$PLS_ROLE" = "$pls_component" ] || return 1
    [ -n "$PLS_NAME" ] && [ -n "$PLS_VERSION" ] && [ -n "$PLS_ARCH" ] \
        && [ -n "$PLS_SHA" ] && [ -n "$PLS_BUILD" ] || return 1
    case "$PLS_SHA" in *[!0123456789abcdef]*) return 1 ;; esac
    case "$PLS_BUILD" in *[!0123456789abcdef]*) return 1 ;; esac
    [ "${#PLS_SHA}" -eq 64 ] && [ "${#PLS_BUILD}" -eq 64 ] || return 1
    PLS_HAS_PRIOR=0
    PLS_PRIOR_ROLE=""
    PLS_PRIOR_ROUTE=""
    PLS_PRIOR_POLICY=""
    PLS_PRIOR_NAME=""
    PLS_PRIOR_VERSION=""
    PLS_PRIOR_ARCH=""
    PLS_PRIOR_SHA=""
    PLS_PRIOR_BUILD=""
    PLS_HAS_ADOPT_PRIOR=0
    PLS_ADOPT_PRIOR_ROLE=""
    PLS_ADOPT_PRIOR_ROUTE=""
    PLS_ADOPT_PRIOR_NAME=""
    PLS_ADOPT_PRIOR_VERSION=""
    PLS_ADOPT_PRIOR_ARCH=""
    pls_prior_keys=0
    pls_adopt_prior_keys=0
    if [ "$PLS_PHASE" != "complete" ]; then
        pls_prior_keys=$(awk -v wanted="[$pls_section]" '
            /^\[/ { active = ($0 == wanted); next }
            active && /^(prior_role|prior_route|prior_service_policy|prior_package_name|prior_package_version|prior_package_arch|prior_artifact_sha256|prior_payload_build_id)=/ { count++ }
            END { print count + 0 }
        ' "$pls_file")
        pls_adopt_prior_keys=$(awk -v wanted="[$pls_section]" '
            /^\[/ { active = ($0 == wanted); next }
            active && /^(adopt_prior_role|adopt_prior_route|adopt_prior_package_name|adopt_prior_package_version|adopt_prior_package_arch)=/ { count++ }
            END { print count + 0 }
        ' "$pls_file")
    fi
    case "${pls_prior_keys}:${pls_adopt_prior_keys}" in
        0:0|8:0|0:5) ;;
        *) return 1 ;;
    esac
    if [ "$pls_prior_keys" -eq 8 ]; then
        PLS_PRIOR_ROLE=$(receipt_value "$pls_file" "$pls_section" prior_role 2>/dev/null) || return 1
        if ! PLS_PRIOR_ROUTE=$(receipt_value "$pls_file" "$pls_section" prior_route 2>/dev/null) \
            || ! PLS_PRIOR_POLICY=$(receipt_value "$pls_file" "$pls_section" prior_service_policy 2>/dev/null) \
            || ! PLS_PRIOR_NAME=$(receipt_value "$pls_file" "$pls_section" prior_package_name 2>/dev/null) \
            || ! PLS_PRIOR_VERSION=$(receipt_value "$pls_file" "$pls_section" prior_package_version 2>/dev/null) \
            || ! PLS_PRIOR_ARCH=$(receipt_value "$pls_file" "$pls_section" prior_package_arch 2>/dev/null) \
            || ! PLS_PRIOR_SHA=$(receipt_value "$pls_file" "$pls_section" prior_artifact_sha256 2>/dev/null) \
            || ! PLS_PRIOR_BUILD=$(receipt_value "$pls_file" "$pls_section" prior_payload_build_id 2>/dev/null); then
            return 1
        fi
        case "$PLS_PRIOR_ROLE:$PLS_PRIOR_ROUTE:$PLS_PRIOR_POLICY" in
            "$pls_component":deb:start|"$pls_component":deb:skip-service|"$pls_component":rpm:start|"$pls_component":rpm:skip-service) ;;
            *) return 1 ;;
        esac
        [ -n "$PLS_PRIOR_NAME" ] && [ -n "$PLS_PRIOR_VERSION" ] && [ -n "$PLS_PRIOR_ARCH" ] || return 1
        case "$PLS_PRIOR_SHA" in *[!0123456789abcdef]*) return 1 ;; esac
        case "$PLS_PRIOR_BUILD" in *[!0123456789abcdef]*) return 1 ;; esac
        [ "${#PLS_PRIOR_SHA}" -eq 64 ] && [ "${#PLS_PRIOR_BUILD}" -eq 64 ] || return 1
        PLS_HAS_PRIOR=1
    elif [ "$pls_adopt_prior_keys" -eq 5 ]; then
        PLS_ADOPT_PRIOR_ROLE=$(receipt_value "$pls_file" "$pls_section" adopt_prior_role 2>/dev/null) || return 1
        if ! PLS_ADOPT_PRIOR_ROUTE=$(receipt_value "$pls_file" "$pls_section" adopt_prior_route 2>/dev/null) \
            || ! PLS_ADOPT_PRIOR_NAME=$(receipt_value "$pls_file" "$pls_section" adopt_prior_package_name 2>/dev/null) \
            || ! PLS_ADOPT_PRIOR_VERSION=$(receipt_value "$pls_file" "$pls_section" adopt_prior_package_version 2>/dev/null) \
            || ! PLS_ADOPT_PRIOR_ARCH=$(receipt_value "$pls_file" "$pls_section" adopt_prior_package_arch 2>/dev/null); then
            return 1
        fi
        case "$PLS_ADOPT_PRIOR_ROLE:$PLS_ADOPT_PRIOR_ROUTE" in
            "$pls_component":deb|"$pls_component":rpm) ;;
            *) return 1 ;;
        esac
        [ -n "$PLS_ADOPT_PRIOR_NAME" ] && [ -n "$PLS_ADOPT_PRIOR_VERSION" ] && [ -n "$PLS_ADOPT_PRIOR_ARCH" ] || return 1
        PLS_HAS_ADOPT_PRIOR=1
    fi
    return 0
}

package_find_owner() {
    pfo_file="$1"
    pfo_name="$2"
    pfo_version="$3"
    pfo_arch="$4"
    PFO_COUNT=0
    PFO_MATCH=""
    PFO_HAS_ADOPT_PRIOR=0
    PFO_ADOPT_PRIOR_ROLE=""
    PFO_ADOPT_PRIOR_ROUTE=""
    PFO_ADOPT_PRIOR_NAME=""
    PFO_ADOPT_PRIOR_VERSION=""
    PFO_ADOPT_PRIOR_ARCH=""
    for pfo_component in journal cli desktop tmux; do
        if ! package_load_section "$pfo_file" "$pfo_component"; then
            continue
        fi
        [ "$PLS_ROUTE" = "$PKG_VARIANT" ] || continue
        pfo_match=""
        if [ "$PLS_NAME" = "$pfo_name" ] && [ "$PLS_VERSION" = "$pfo_version" ] && [ "$PLS_ARCH" = "$pfo_arch" ]; then
            pfo_match="target"
        fi
        if [ "$PLS_HAS_PRIOR" -eq 1 ] && [ "$PLS_PRIOR_ROUTE" = "$PKG_VARIANT" ] \
            && [ "$PLS_PRIOR_NAME" = "$pfo_name" ] \
            && [ "$PLS_PRIOR_VERSION" = "$pfo_version" ] && [ "$PLS_PRIOR_ARCH" = "$pfo_arch" ]; then
            [ -n "$pfo_match" ] && pfo_match="both" || pfo_match="prior"
        elif [ "$PLS_HAS_ADOPT_PRIOR" -eq 1 ] && [ "$PLS_ADOPT_PRIOR_ROUTE" = "$PKG_VARIANT" ] \
            && [ "$PLS_ADOPT_PRIOR_NAME" = "$pfo_name" ] \
            && [ "$PLS_ADOPT_PRIOR_VERSION" = "$pfo_version" ] && [ "$PLS_ADOPT_PRIOR_ARCH" = "$pfo_arch" ]; then
            [ -n "$pfo_match" ] && pfo_match="both" || pfo_match="prior"
        fi
        [ -n "$pfo_match" ] || continue
        PFO_COUNT=$((PFO_COUNT + 1))
        [ "$PFO_COUNT" -eq 1 ] || continue
        PFO_MATCH="$pfo_match"
        PFO_PHASE="$PLS_PHASE"
        PFO_ROLE="$PLS_ROLE"
        PFO_ROUTE="$PLS_ROUTE"
        PFO_POLICY="$PLS_POLICY"
        PFO_NAME="$PLS_NAME"
        PFO_VERSION="$PLS_VERSION"
        PFO_ARCH="$PLS_ARCH"
        PFO_SHA="$PLS_SHA"
        PFO_BUILD="$PLS_BUILD"
        PFO_HAS_PRIOR="$PLS_HAS_PRIOR"
        PFO_PRIOR_ROLE="$PLS_PRIOR_ROLE"
        PFO_PRIOR_ROUTE="$PLS_PRIOR_ROUTE"
        PFO_PRIOR_POLICY="$PLS_PRIOR_POLICY"
        PFO_PRIOR_NAME="$PLS_PRIOR_NAME"
        PFO_PRIOR_VERSION="$PLS_PRIOR_VERSION"
        PFO_PRIOR_ARCH="$PLS_PRIOR_ARCH"
        PFO_PRIOR_SHA="$PLS_PRIOR_SHA"
        PFO_PRIOR_BUILD="$PLS_PRIOR_BUILD"
        PFO_HAS_ADOPT_PRIOR="$PLS_HAS_ADOPT_PRIOR"
        PFO_ADOPT_PRIOR_ROLE="$PLS_ADOPT_PRIOR_ROLE"
        PFO_ADOPT_PRIOR_ROUTE="$PLS_ADOPT_PRIOR_ROUTE"
        PFO_ADOPT_PRIOR_NAME="$PLS_ADOPT_PRIOR_NAME"
        PFO_ADOPT_PRIOR_VERSION="$PLS_ADOPT_PRIOR_VERSION"
        PFO_ADOPT_PRIOR_ARCH="$PLS_ADOPT_PRIOR_ARCH"
    done
}

package_owner_matches_target() {
    if [ "$PQ_ACTIVE" -eq 1 ]; then
        [ "$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone verification 2>/dev/null || true)" = "minisign+ml-dsa-65" ] || return 1
    fi
    [ "$PFO_ROLE" = "$PC_ROLE" ] && [ "$PFO_ROUTE" = "$PC_ROUTE" ] \
        && [ "$PFO_POLICY" = "$PC_POLICY" ] && [ "$PFO_NAME" = "$PC_NAME" ] \
        && [ "$PFO_VERSION" = "$PC_VERSION" ] && [ "$PFO_ARCH" = "$PC_ARCH" ] \
        && [ "$PFO_SHA" = "$PC_SHA" ] && [ "$PFO_BUILD" = "$PC_BUILD" ]
}

package_set_no_prior() {
    PC_HAS_PRIOR=0
    PC_PRIOR_ROLE=""
    PC_PRIOR_ROUTE=""
    PC_PRIOR_POLICY=""
    PC_PRIOR_NAME=""
    PC_PRIOR_VERSION=""
    PC_PRIOR_ARCH=""
    PC_PRIOR_SHA=""
    PC_PRIOR_BUILD=""
    PC_HAS_ADOPT_PRIOR=0
    PC_ADOPT_PRIOR_ROLE=""
    PC_ADOPT_PRIOR_ROUTE=""
    PC_ADOPT_PRIOR_NAME=""
    PC_ADOPT_PRIOR_VERSION=""
    PC_ADOPT_PRIOR_ARCH=""
}

package_set_prior_from_owner_target() {
    package_set_no_prior
    PC_HAS_PRIOR=1
    PC_PRIOR_ROLE="$PFO_ROLE"
    PC_PRIOR_ROUTE="$PFO_ROUTE"
    PC_PRIOR_POLICY="$PFO_POLICY"
    PC_PRIOR_NAME="$PFO_NAME"
    PC_PRIOR_VERSION="$PFO_VERSION"
    PC_PRIOR_ARCH="$PFO_ARCH"
    PC_PRIOR_SHA="$PFO_SHA"
    PC_PRIOR_BUILD="$PFO_BUILD"
}

package_set_prior_from_owner_prior() {
    package_set_no_prior
    PC_HAS_PRIOR=1
    PC_PRIOR_ROLE="$PFO_PRIOR_ROLE"
    PC_PRIOR_ROUTE="$PFO_PRIOR_ROUTE"
    PC_PRIOR_POLICY="$PFO_PRIOR_POLICY"
    PC_PRIOR_NAME="$PFO_PRIOR_NAME"
    PC_PRIOR_VERSION="$PFO_PRIOR_VERSION"
    PC_PRIOR_ARCH="$PFO_PRIOR_ARCH"
    PC_PRIOR_SHA="$PFO_PRIOR_SHA"
    PC_PRIOR_BUILD="$PFO_PRIOR_BUILD"
}

package_set_adopt_prior_from_owner() {
    package_set_no_prior
    PC_HAS_ADOPT_PRIOR=1
    PC_ADOPT_PRIOR_ROLE="$PFO_ADOPT_PRIOR_ROLE"
    PC_ADOPT_PRIOR_ROUTE="$PFO_ADOPT_PRIOR_ROUTE"
    PC_ADOPT_PRIOR_NAME="$PFO_ADOPT_PRIOR_NAME"
    PC_ADOPT_PRIOR_VERSION="$PFO_ADOPT_PRIOR_VERSION"
    PC_ADOPT_PRIOR_ARCH="$PFO_ADOPT_PRIOR_ARCH"
}

package_receipt_all_converged() {
    prac_file="$1"
    prac_just_completed="${2:-}"
    prac_mdir="${SCRATCH_DIR}/manifest"
    prac_prior_verif=$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone verification 2>/dev/null || true)
    prac_any=0
    for prac_comp in journal cli desktop tmux; do
        receipt_value "$prac_file" "component:${prac_comp}" role >/dev/null 2>&1 || continue
        prac_any=1
        prac_ph=$(receipt_value "$prac_file" "component:${prac_comp}" phase 2>/dev/null || true)
        prac_st=$(receipt_value "$prac_file" "component:${prac_comp}" status 2>/dev/null || true)
        [ "$prac_ph" = "complete" ] && [ "$prac_st" = "installed" ] || return 1
        prac_key="$prac_comp"
        [ "$prac_comp" != "cli" ] || prac_key="journal"
        prac_route=$(receipt_value "$prac_file" "component:${prac_comp}" route 2>/dev/null || true)
        prac_base="${prac_mdir}/components/${prac_key}/arches/${HOST_ARCH}/${prac_route}"
        if [ -d "$prac_base" ]; then
            prac_ev=$(cat "${prac_base}/package_identity/version" 2>/dev/null || true)
            prac_ea=$(cat "${prac_base}/package_identity/arch" 2>/dev/null || true)
            prac_es=$(cat "${prac_base}/sha256" 2>/dev/null || true)
            prac_eb=$(cat "${prac_base}/payload_build_id" 2>/dev/null || true)
            [ "$(receipt_value "$prac_file" "component:${prac_comp}" package_version 2>/dev/null || true)" = "$prac_ev" ] || return 1
            [ "$(receipt_value "$prac_file" "component:${prac_comp}" package_arch 2>/dev/null || true)" = "$prac_ea" ] || return 1
            [ "$(receipt_value "$prac_file" "component:${prac_comp}" artifact_sha256 2>/dev/null || true)" = "$prac_es" ] || return 1
            [ "$(receipt_value "$prac_file" "component:${prac_comp}" payload_build_id 2>/dev/null || true)" = "$prac_eb" ] || return 1
            if [ "$PQ_ACTIVE" -eq 1 ] && [ "$prac_prior_verif" != "minisign+ml-dsa-65" ]; then
                prac_seen=0
                [ "$prac_comp" != "$prac_just_completed" ] || prac_seen=1
                case " ${SUCCEEDED_COMPONENTS:-} " in *" ${prac_comp} "*) prac_seen=1 ;; esac
                case " ${UNCHANGED_COMPONENTS:-} " in *" ${prac_comp} "*) prac_seen=1 ;; esac
                [ "$prac_seen" -eq 1 ] || return 1
            fi
        fi
    done
    [ "$prac_any" -eq 1 ]
}

package_stage_header_for_sections() {
    pshs_sections="$1"
    pshs_out="$2"
    pshs_force_pending="$3"
    pshs_just_completed="${4:-}"
    pshs_pending=0
    if [ "$pshs_force_pending" -eq 1 ] || [ "${PACKAGE_MORE_PENDING:-0}" -eq 1 ]; then
        pshs_pending=1
    elif ! package_receipt_all_converged "$pshs_sections" "$pshs_just_completed"; then
        pshs_pending=1
    fi
    pshs_plat="$RESOLVED_VERSION"
    if [ "$pshs_pending" -eq 1 ]; then
        pshs_prior_plat=$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone platform_version 2>/dev/null || true)
        [ -z "$pshs_prior_plat" ] || pshs_plat="$pshs_prior_plat"
    fi
    {
        printf "[solstone]\n"
        printf "schema_version=1\n"
        printf "platform_version=%s\n" "$pshs_plat"
        printf "lane=%s\n" "$OPT_LANE"
        printf "origin=%s\n" "$OPT_ORIGIN"
        printf "arch=%s\n" "$HOST_ARCH"
        printf "verification=%s\n" "$(package_receipt_verification)"
        printf "installer_revision=%s\n" "$INSTALLER_REVISION"
        if [ "$pshs_pending" -eq 1 ]; then
            printf "phase=pending\n"
            printf "intended_platform_version=%s\n" "$RESOLVED_VERSION"
        else
            printf "phase=complete\n"
        fi
    } > "$pshs_out"
}

finalize_package_receipt_complete() {
    [ "${PACKAGE_HELPER_READY:-0}" -eq 1 ] || return 0
    [ -n "${PACKAGE_RECEIPT_FILE:-}" ] && [ -s "$PACKAGE_RECEIPT_FILE" ] || return 0
    ! package_receipt_records_nothing "$PACKAGE_RECEIPT_FILE" || return 0
    [ "${PACKAGE_MORE_PENDING:-0}" -eq 0 ] || return 0
    package_receipt_all_converged "$PACKAGE_RECEIPT_FILE" || return 0
    fprc_cur_phase=$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone phase 2>/dev/null || true)
    fprc_cur_plat=$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone platform_version 2>/dev/null || true)
    if [ "$fprc_cur_phase" = "complete" ] && [ "$fprc_cur_plat" = "$RESOLVED_VERSION" ]; then
        return 0
    fi
    fprc_sections="${SCRATCH_DIR}/package-final-sections.$$"
    fprc_next="${SCRATCH_DIR}/package-final-next.$$"
    : > "$fprc_sections" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 102)"
    for fprc_existing in journal cli desktop tmux; do
        if receipt_value "$PACKAGE_RECEIPT_FILE" "component:${fprc_existing}" role >/dev/null 2>&1; then
            append_receipt_section "$PACKAGE_RECEIPT_FILE" "component:${fprc_existing}" "$fprc_sections" \
                || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 63)"
        fi
    done
    package_stage_header_for_sections "$fprc_sections" "$fprc_next" 0 \
        || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 102)"
    cat "$fprc_sections" >> "$fprc_next" \
        || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 63)"
    if cmp -s "$fprc_next" "$PACKAGE_RECEIPT_FILE"; then
        rm -f "$fprc_sections" "$fprc_next" 2>/dev/null || true
        return 0
    fi
    mark_mutation_started
    fprc_len=$(wc -c < "$fprc_next" | tr -d '[:space:]')
    if ! fprc_result=$({ printf "WRITE_ETC_RECEIPT %s\n" "$fprc_len"; cat "$fprc_next"; } | run_pkg_helper); then
        package_protocol_failure "$fprc_result" "receipt-write-failed" "$(solstone_msg 69)"
    fi
    [ "$fprc_result" = "OK" ] || package_protocol_failure "$fprc_result" "receipt-write-failed" "$(solstone_msg 69)"
    cp "$fprc_next" "$PACKAGE_RECEIPT_FILE" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 95)"
    rm -f "$fprc_sections" "$fprc_next" 2>/dev/null || true
}

package_publish_phase() {
    ppp_component="$1"
    ppp_phase="$2"
    ppp_status="$3"
    ppp_section="${SCRATCH_DIR}/package-section.${ppp_component}.$$"
    ppp_sections="${SCRATCH_DIR}/package-sections.${ppp_component}.$$"
    ppp_receipt="${SCRATCH_DIR}/package-receipt-next.$$"
    {
        printf "[component:%s]\n" "$ppp_component"
        printf "phase=%s\n" "$ppp_phase"
        printf "status=%s\n" "$ppp_status"
        printf "role=%s\n" "$PC_ROLE"
        printf "route=%s\n" "$PC_ROUTE"
        printf "service_policy=%s\n" "$PC_POLICY"
        printf "package_name=%s\n" "$PC_NAME"
        printf "package_version=%s\n" "$PC_VERSION"
        printf "package_arch=%s\n" "$PC_ARCH"
        printf "artifact_sha256=%s\n" "$PC_SHA"
        printf "payload_build_id=%s\n" "$PC_BUILD"
        if [ "$ppp_phase" != "complete" ] && [ "$PC_HAS_PRIOR" -eq 1 ]; then
            printf "prior_role=%s\n" "$PC_PRIOR_ROLE"
            printf "prior_route=%s\n" "$PC_PRIOR_ROUTE"
            printf "prior_service_policy=%s\n" "$PC_PRIOR_POLICY"
            printf "prior_package_name=%s\n" "$PC_PRIOR_NAME"
            printf "prior_package_version=%s\n" "$PC_PRIOR_VERSION"
            printf "prior_package_arch=%s\n" "$PC_PRIOR_ARCH"
            printf "prior_artifact_sha256=%s\n" "$PC_PRIOR_SHA"
            printf "prior_payload_build_id=%s\n" "$PC_PRIOR_BUILD"
        elif [ "$ppp_phase" != "complete" ] && [ "${PC_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
            printf "adopt_prior_role=%s\n" "$PC_ADOPT_PRIOR_ROLE"
            printf "adopt_prior_route=%s\n" "$PC_ADOPT_PRIOR_ROUTE"
            printf "adopt_prior_package_name=%s\n" "$PC_ADOPT_PRIOR_NAME"
            printf "adopt_prior_package_version=%s\n" "$PC_ADOPT_PRIOR_VERSION"
            printf "adopt_prior_package_arch=%s\n" "$PC_ADOPT_PRIOR_ARCH"
        fi
    } > "$ppp_section" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 101)"
    : > "$ppp_sections" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 102)"
    for ppp_existing in journal cli desktop tmux; do
        if [ "$ppp_existing" = "$ppp_component" ]; then
            cat "$ppp_section" >> "$ppp_sections" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 101)"
        else
            [ ! -s "$PACKAGE_RECEIPT_FILE" ] || append_receipt_section "$PACKAGE_RECEIPT_FILE" "component:${ppp_existing}" "$ppp_sections" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 63)"
        fi
    done
    ppp_force_pending=0
    ppp_just_done=""
    if [ "$ppp_phase" != "complete" ]; then
        ppp_force_pending=1
    else
        ppp_just_done="$ppp_component"
    fi
    package_stage_header_for_sections "$ppp_sections" "$ppp_receipt" "$ppp_force_pending" "$ppp_just_done" \
        || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 102)"
    cat "$ppp_sections" >> "$ppp_receipt" \
        || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 63)"
    mark_mutation_started
    ppp_len=$(wc -c < "$ppp_receipt" | tr -d '[:space:]')
    if [ "$MOVE_DESKTOP_STEP" -eq 1 ] && [ "$ppp_component" = desktop ]; then MOVE_DESKTOP_WRITTEN=1; fi
    if ! ppp_result=$({ printf "WRITE_ETC_RECEIPT %s\n" "$ppp_len"; cat "$ppp_receipt"; } | run_pkg_helper); then
        package_protocol_failure "$ppp_result" "receipt-write-failed" "$(solstone_msg 69)"
    fi
    [ "$ppp_result" = "OK" ] || package_protocol_failure "$ppp_result" "receipt-write-failed" "$(solstone_msg 69)"
    cp "$ppp_receipt" "$PACKAGE_RECEIPT_FILE" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 95)"
}

package_query_current() {
    pqc_name="$1"
    if ! PQUERY_OUT=$(printf "QUERY_PKG %s %s\n" "$PKG_VARIANT" "$pqc_name" | run_pkg_helper); then
        package_protocol_failure "$PQUERY_OUT" "query-failed" "$(solstone_msg 75 "$pqc_name")"
    fi
    set -- $PQUERY_OUT
    PQUERY_STATE="${1:-}"
    PQUERY_NAME="${2:-}"
    PQUERY_VERSION="${3:-}"
    PQUERY_ARCH="${4:-}"
    case "$PQUERY_STATE" in
        ABSENT)
            [ $# -eq 1 ] || report_exit "refusal" "query-malformed" "$(solstone_msg 313)"
            ;;
        INSTALLED|CONFIG_FILES|UNCONFIGURED)
            if [ $# -ne 4 ] || [ "$PQUERY_NAME" != "$pqc_name" ]; then
                report_exit "refusal" "query-malformed" "$(solstone_msg 314)"
            fi
            ;;
        *) report_exit "refusal" "query-malformed" "$(solstone_msg 315)" ;;
    esac
}

package_fetch_install() {
    pfi_path="${SCRATCH_DIR}/${PC_FILENAME}"
    if [ "$PQ_ACTIVE" -ne 1 ] || [ ! -f "${SCRATCH_DIR}/.pq-preverified.pkg.${PC_ROLE}" ] || [ ! -f "$pfi_path" ]; then
        fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/${PC_FILENAME}" "$pfi_path"
        verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${PC_FILENAME}" "$pfi_path" "$RESOLVED_VERSION"
        verify_sha256 "$pfi_path" "$PC_SHA"
    fi
    case "${PC_BYTES:-}" in
        ""|0*|*[!0-9]*)
            report_exit "refusal" "digest-mismatch" "$(solstone_msg 300)"
            ;;
    esac
    plan_req="PLAN_PKG $PKG_VARIANT $pfi_path $PC_SHA $PC_BYTES $$"
    [ -z "${PKG_EXTRA_OPT:-}" ] || plan_req="$plan_req $PKG_EXTRA_OPT"
    if ! PPLAN_OUT=$(printf "%s\n" "$plan_req" | run_pkg_helper); then
        package_protocol_failure "$PPLAN_OUT" "package-install-failed" "$(solstone_msg 304 "$PC_FILENAME")"
    fi
    case "$PPLAN_OUT" in
        ERROR:*)
            package_protocol_failure "$PPLAN_OUT" "package-install-failed" "$(solstone_msg 304 "$PC_FILENAME")"
            ;;
    esac
    set -- $PPLAN_OUT
    plan_valid=1
    [ "${1:-}" = "PLAN" ] || plan_valid=0
    [ "${2:-}" = "$PKG_VARIANT" ] || plan_valid=0
    plan_staged="${4:-}"
    plan_rel=${plan_staged#"${EXPECTED_STAGE_DIR}/"}
    plan_slot=${plan_rel%%/*}
    plan_base=${plan_rel#*/}
    plan_path_ok=1
    if [ -z "$plan_staged" ] || [ "$plan_rel" = "$plan_staged" ] || [ "$plan_base" != "$PC_FILENAME" ]; then
        plan_path_ok=0
    fi
    case "$plan_base" in
        */*|""|.|..) plan_path_ok=0 ;;
    esac
    case "$plan_slot" in
        pkg.*[!A-Za-z0-9._-]*|pkg.|pkg..|pkg.*..*) plan_path_ok=0 ;;
        pkg.?*) ;;
        *) plan_path_ok=0 ;;
    esac
    if [ "$plan_path_ok" -eq 1 ]; then
        ACTIVE_STAGED_PKG="$plan_staged"
        if [ -L "$plan_staged" ] || [ ! -f "$plan_staged" ]; then
            plan_valid=0
        fi
    else
        plan_valid=0
    fi
    case "$PKG_VARIANT" in
        deb)
            [ "${3:-}" = "reinstall" ] || plan_valid=0
            [ "${5:-}" = "apt-get" ] || plan_valid=0
            [ "${6:-}" = "update;" ] || plan_valid=0
            [ "${7:-}" = "DEBIAN_FRONTEND=noninteractive" ] || plan_valid=0
            [ "${8:-}" = "apt-get" ] || plan_valid=0
            [ "${9:-}" = "install" ] || plan_valid=0
            [ "${10:-}" = "-y" ] || plan_valid=0
            [ "${11:-}" = "--reinstall" ] || plan_valid=0
            [ "${12:-}" = "--no-remove" ] || plan_valid=0
            if [ "${PKG_EXTRA_OPT:-}" = "no-weak-deps" ]; then
                [ "$#" -eq 14 ] || plan_valid=0
                [ "${13:-}" = "--no-install-recommends" ] || plan_valid=0
                [ "${14:-}" = "$plan_staged" ] || plan_valid=0
            else
                [ "$#" -eq 13 ] || plan_valid=0
                [ "${13:-}" = "$plan_staged" ] || plan_valid=0
            fi
            ;;
        rpm)
            case "${3:-}" in
                install|reinstall) ;;
                *) plan_valid=0 ;;
            esac
            case "${5:-}" in
                dnf)
                    [ "${6:-}" = "-y" ] || plan_valid=0
                    [ "${7:-}" = "--setopt=localpkg_gpgcheck=False" ] || plan_valid=0
                    if [ "${PKG_EXTRA_OPT:-}" = "no-weak-deps" ]; then
                        [ "$#" -eq 10 ] || plan_valid=0
                        [ "${8:-}" = "--setopt=install_weak_deps=False" ] || plan_valid=0
                        [ "${9:-}" = "${3:-}" ] || plan_valid=0
                        [ "${10:-}" = "$plan_staged" ] || plan_valid=0
                    else
                        [ "$#" -eq 9 ] || plan_valid=0
                        [ "${8:-}" = "${3:-}" ] || plan_valid=0
                        [ "${9:-}" = "$plan_staged" ] || plan_valid=0
                    fi
                    ;;
                zypper)
                    [ "${6:-}" = "--non-interactive" ] || plan_valid=0
                    [ "${7:-}" = "install" ] || plan_valid=0
                    [ "${8:-}" = "--allow-unsigned-rpm" ] || plan_valid=0
                    if [ "${PKG_EXTRA_OPT:-}" = "no-weak-deps" ]; then
                        [ "${9:-}" = "--no-recommends" ] || plan_valid=0
                    else
                        [ "${9:-}" = "--recommends" ] || plan_valid=0
                    fi
                    if [ "${3:-}" = "reinstall" ]; then
                        [ "$#" -eq 11 ] || plan_valid=0
                        [ "${10:-}" = "--force" ] || plan_valid=0
                        [ "${11:-}" = "$plan_staged" ] || plan_valid=0
                    else
                        [ "$#" -eq 10 ] || plan_valid=0
                        [ "${10:-}" = "$plan_staged" ] || plan_valid=0
                    fi
                    ;;
                *) plan_valid=0 ;;
            esac
            ;;
        *) plan_valid=0 ;;
    esac

    if [ "$plan_valid" -eq 0 ]; then
        report_exit "refusal" "plan-invalid" "$(solstone_msg 300)"
    fi

    plan_action="$3"
    shift 4
    display_cmd="$*"

    rm -f "$pfi_path" "${SCRATCH_DIR}/.pq-preverified.pkg.${PC_ROLE}" 2>/dev/null || true

    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${PC_FILENAME}" "$plan_staged" "$RESOLVED_VERSION"

    if [ "$OPT_CONFIRM_PACKAGE_COMMAND" -eq 1 ]; then
        if [ "$OPT_JSON" -eq 1 ]; then
            consent_to_tty=0
        elif { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
            consent_to_tty=1
        else
            consent_to_tty=0
        fi

        if [ "$consent_to_tty" -eq 1 ]; then
            printf '%s\n' "$display_cmd" > /dev/tty
        else
            printf '%s\n' "$display_cmd" >&2
        fi

        if [ "$OPT_YES" -eq 1 ]; then
            : # approve
        elif [ "$OPT_NON_INTERACTIVE" -eq 1 ]; then
            package_command_declined consent-required "$(solstone_msg 299)"
        elif ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
            package_command_declined consent-required "$(solstone_msg 299)"
        else
            if [ "$consent_to_tty" -eq 1 ]; then
                printf '%s\n' "$(SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 343 "yes" "no")" > /dev/tty
            else
                printf '%s\n' "$(solstone_msg 343 "yes" "no")" >&2
            fi
            if read -r consent_reply < /dev/tty; then
                package_reply_is_yes "$consent_reply" \
                    || package_command_declined consent-declined "$(solstone_msg 301)"
            else
                package_command_declined consent-required "$(solstone_msg 299)"
            fi
        fi

        verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${PC_FILENAME}" "$plan_staged" "$RESOLVED_VERSION"
    fi

    mark_mutation_started
    if [ "$PC_PUBLISH_INTENDED" -eq 1 ]; then
        package_publish_phase "$PC_ROLE" intended intended
    fi

    apply_req="APPLY_PKG $PKG_VARIANT $plan_staged $plan_action $PC_SHA $PC_BYTES"
    [ -z "${PKG_EXTRA_OPT:-}" ] || apply_req="$apply_req $PKG_EXTRA_OPT"
    pfi_apply_rc=0
    PINSTALL_OUT=$(printf "%s\n" "$apply_req" | run_pkg_helper) || pfi_apply_rc=$?
    if [ "$pfi_apply_rc" -ne 0 ] || [ "$PINSTALL_OUT" != "OK" ]; then
        case "$PINSTALL_OUT" in
            ERROR:archive-missing|ERROR:archive-missing\ *|ERROR:archive-unparseable|ERROR:archive-unparseable\ *|ERROR:digest-mismatch|ERROR:stale-plan|ERROR:plan-invalid|ERROR:stage-owner-invalid|ERROR:stage-dir-invalid|ERROR:package-locked|ERROR:lock-dir-symlink|ERROR:lock-file-symlink|ERROR:unsupported-pkg-type|ERROR:test-flags-forbidden|ERROR:helper-missing)
                ;;
            *)
                mark_mutation_ambiguous
                ;;
        esac
        package_protocol_failure "$PINSTALL_OUT" "package-install-failed" "$(solstone_msg 161 "$PC_FILENAME")"
    fi
    ACTIVE_STAGED_PKG=""
    PC_PUBLISH_INTENDED=0
    package_query_current "$PC_NAME"
    if [ "$PQUERY_STATE" != "INSTALLED" ] || [ "$PQUERY_NAME" != "$PC_NAME" ] \
        || [ "$PQUERY_VERSION" != "$PC_VERSION" ] || [ "$PQUERY_ARCH" != "$PC_ARCH" ]; then
        mark_mutation_ambiguous
        report_exit "refusal" "package-install-failed" "$(solstone_msg 187 "$PC_NAME")"
    fi
}

package_command_declined() {
    if [ "$MOVE_DESKTOP_STEP" -eq 1 ] && [ "$PC_ROLE" = desktop ]; then
        MOVE_PACKAGE_DECLINED=1
        if [ "$MOVE_DESKTOP_FRESH" -eq 1 ]; then
            move_restore_options
            TMUX_MOVE_STATUS="kept"
            TMUX_MOVE_REASON="declined"
            REPORT_COMPONENTS=$(remove_word "$REPORT_COMPONENTS" desktop)
            MOVE_DESKTOP_ROUTE=""
            PACKAGE_MORE_PENDING=0
            finalize_package_receipt_complete
            settle_empty_package_receipt
            MOVE_ROOT_MESSAGE="$(solstone_msg 361)"
            report_exit "success" "installed" "$MOVE_ROOT_MESSAGE"
        fi
    fi
    report_exit refusal "$1" "$2"
}

package_app_service() {
    pas_role="$1"
    pas_action="$2"
    case "$pas_role" in desktop) pas_name=solstone-linux ;; tmux) pas_name=solstone-tmux ;; *) return 0 ;; esac
    pas_binary="/usr/bin/$pas_name"
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then
        pas_binary="${SOLSTONE_FAKE_ROOT}/usr/bin/$pas_name"
    fi
    [ -x "$pas_binary" ] || report_exit refusal setup-failed "$(solstone_msg 311 "$pas_binary")"
    "$pas_binary" "$pas_action" >&2 || report_exit refusal setup-failed "$(solstone_msg 353 "$pas_role")"
}

package_run_setup() {
    case "$PC_ROLE" in
        desktop|tmux)
            [ "$OPT_NO_START" -eq 1 ] || package_app_service "$PC_ROLE" install-service
            return 0 ;;
    esac
    [ "$PC_ROLE" = "journal" ] || return 0
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ]; then
        [ -n "${SOLSTONE_FAKE_ROOT:-}" ] || report_exit "refusal" "setup-failed" "$(solstone_msg 154)"
        JOURNAL_LAUNCHER=$(installed_journal_launcher "$PC_VERSION" "${SOLSTONE_FAKE_ROOT}/usr/bin")
    else
        JOURNAL_LAUNCHER=$(installed_journal_launcher "$PC_VERSION" /usr/bin)
    fi
    [ -x "$JOURNAL_LAUNCHER" ] || report_exit "refusal" "setup-failed" "$(solstone_msg 310)"
    JOURNAL_COMMAND=$(installed_journal_command "$PC_VERSION" "${JOURNAL_LAUNCHER%/*}")
    set -- setup --yes --installer-transaction
    [ "$OPT_NO_START" -eq 0 ] || set -- "$@" --skip-service
    prs_status=0
    if installer_owns_journal_handoff; then
        (
            SOLSTONE_INSTALLER_NO_HANDOFF=1
            export SOLSTONE_INSTALLER_NO_HANDOFF
            run_installed_journal "${JOURNAL_LAUNCHER%/*}" "$PC_VERSION" "$@"
        ) >&2 || prs_status=$?
    else
        run_installed_journal "${JOURNAL_LAUNCHER%/*}" "$PC_VERSION" "$@" >&2 || prs_status=$?
    fi
    [ "$prs_status" -eq 0 ] && return 0
    if [ "$prs_status" -eq "$JOURNAL_SETUP_MODELS_UNFINISHED" ]; then
        report_exit "refusal" "setup-failed" "$(journal_models_unfinished_message "$JOURNAL_COMMAND" "$(solstone_msg 342 "install.sh")")"
    fi
    report_exit "refusal" "setup-failed" "$(solstone_msg 250 "install.sh" "$JOURNAL_COMMAND" "install-models --variant auto")"
}

installed_journal_command() {
    case "${1%%-*}" in
        ''|0.*|1.*|2.0.[0-9]|2.0.[12][0-9]) printf '%s' "${2:+$2/}journal" ;;
        *) printf '%s' "${2:+$2/}solstone journal" ;;
    esac
}

installed_journal_launcher() {
    case "$(installed_journal_command "$1")" in
        journal) printf '%s/journal' "$2" ;;
        *) printf '%s/solstone' "$2" ;;
    esac
}

run_installed_journal() (
    rij_bin_dir="$1"
    rij_command=$(installed_journal_command "$2")
    shift 2
    case "$rij_command" in
        journal) exec "$rij_bin_dir/journal" "$@" ;;
        *) exec "$rij_bin_dir/solstone" journal "$@" ;;
    esac
)

JOURNAL_SETUP_MODELS_UNFINISHED=80

journal_models_unfinished_message() {
    printf '%s' "$(solstone_msg 393 "$1" "install-models --variant auto" "$2")"
}

journal_tree_shape_present() {
    jtsp_prefix="${JOURNAL_PREFIX:-$OPT_PREFIX}"
    [ -e "${jtsp_prefix}/current" ] || [ -L "${jtsp_prefix}/current" ] \
        || [ -e "${jtsp_prefix}/install-receipt" ] || [ -L "${jtsp_prefix}/install-receipt" ]
}

package_complete_after_payload() {
    package_run_setup
    package_publish_phase "$PC_ROLE" complete installed
    SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${PC_ROLE}"
}

package_candidate_is_older() {
    pcio_installed="$1"
    pcio_candidate="$2"
    if [ "$PKG_VARIANT" = "deb" ]; then
        command -v dpkg >/dev/null 2>&1 \
            || report_exit "refusal" "query-unavailable" "$(solstone_msg 147 "dpkg")"
        dpkg --compare-versions "$pcio_candidate" lt "$pcio_installed"
        return $?
    fi
    pcio_first=$(printf '%s\n%s\n' "$pcio_installed" "$pcio_candidate" | sort -V | head -n 1)
    [ "$pcio_first" = "$pcio_candidate" ] && [ "$pcio_installed" != "$pcio_candidate" ]
}

semver_is_older() {
    sio_a="$1"
    sio_b="$2"
    is_canonical_version "$sio_a" && is_canonical_version "$sio_b" || return 1
    LC_ALL=C awk -v a="$sio_a" -v b="$sio_b" '
        function cmp_dec(x, y) {
            if (length(x) != length(y)) return (length(x) < length(y)) ? -1 : 1
            if (x == y) return 0
            return (x < y) ? -1 : 1
        }
        BEGIN {
            split(a, pa, "."); split(b, pb, ".")
            for (i = 1; i <= 3; i++) {
                c = cmp_dec(pa[i], pb[i])
                if (c != 0) exit (c < 0 ? 0 : 1)
            }
            exit 1
        }
    '
}

coordinate_is_older() {
    cio_cand="$1"
    cio_inst="$2"
    is_catalogue_coordinate "$cio_cand" && is_catalogue_coordinate "$cio_inst" || return 1
    cio_cand_rev=""
    cio_inst_rev=""
    if is_revised_coordinate "$cio_cand"; then
        cio_cand_core="${cio_cand%-r*}"
        cio_cand_rev="${cio_cand##*-r}"
    else
        cio_cand_core="$cio_cand"
    fi
    if is_revised_coordinate "$cio_inst"; then
        cio_inst_core="${cio_inst%-r*}"
        cio_inst_rev="${cio_inst##*-r}"
    else
        cio_inst_core="$cio_inst"
    fi
    if [ -n "$cio_cand_rev" ] && [ -z "$cio_inst_rev" ]; then
        return 1
    fi
    if [ -z "$cio_cand_rev" ] && [ -n "$cio_inst_rev" ]; then
        return 0
    fi
    if [ "$cio_cand_core" != "$cio_inst_core" ]; then
        semver_is_older "$cio_cand_core" "$cio_inst_core"
        return $?
    fi
    if [ -n "$cio_cand_rev" ]; then
        revision_is_older "$cio_cand_rev" "$cio_inst_rev"
        return $?
    fi
    return 1
}

preflight_journal_downgrade() {
    [ "$OPT_UNINSTALL" -eq 0 ] || return 0
    pjd_version=$(cat "${manifest_dir}/components/journal/version")
    pjd_desktop_version=""
    if [ -f "${manifest_dir}/components/desktop/version" ]; then
        pjd_desktop_version=$(cat "${manifest_dir}/components/desktop/version")
    fi

    if [ -n "$PQ_RECOVERED" ]; then
        if coordinate_is_older "$RESOLVED_VERSION" "$drf_floor"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$RESOLVED_VERSION" "$drf_floor" "--version")"
        fi
        if [ -z "$pjd_desktop_version" ] || semver_is_older "$pjd_desktop_version" "$drf_version"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_desktop_version" "$drf_version" "--version")"
        fi
    fi

    pjd_tree_rcpt=$(tree_receipt_path)
    if [ -f "$pjd_tree_rcpt" ] && [ ! -L "$pjd_tree_rcpt" ] && [ -r "$pjd_tree_rcpt" ]; then
        pjd_tree_coord=$(receipt_value "$pjd_tree_rcpt" solstone platform_version 2>/dev/null || true)
        if [ -n "$pjd_tree_coord" ] && coordinate_is_older "$RESOLVED_VERSION" "$pjd_tree_coord"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$RESOLVED_VERSION" "$pjd_tree_coord" "--version")"
        fi
    fi
    pjd_pkg_rcpt=$(package_receipt_path)
    if [ -f "$pjd_pkg_rcpt" ] && [ ! -L "$pjd_pkg_rcpt" ] && [ -r "$pjd_pkg_rcpt" ] \
        && ! package_receipt_records_nothing "$pjd_pkg_rcpt"; then
        pjd_pkg_coord=$(receipt_value "$pjd_pkg_rcpt" solstone platform_version 2>/dev/null || true)
        if [ -n "$pjd_pkg_coord" ] && coordinate_is_older "$RESOLVED_VERSION" "$pjd_pkg_coord"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$RESOLVED_VERSION" "$pjd_pkg_coord" "--version")"
        fi
    fi

    for pjd_pcomp in $PACKAGE_SELECTED_COMPONENTS; do
        case "$pjd_pcomp" in
            journal|cli) pjd_pkey="journal" ;;
            desktop) pjd_pkey="desktop" ;;
            *) continue ;;
        esac
        pjd_name=$(cat "${manifest_dir}/components/${pjd_pkey}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name")
        pjd_package_version=$(cat "${manifest_dir}/components/${pjd_pkey}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/version")
        package_probe_identity "$pjd_name"
        if [ "$PPROBE_STATE" = INSTALLED ] && package_candidate_is_older "$PPROBE_VERSION" "$pjd_package_version"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_package_version" "$PPROBE_VERSION" "--version")"
        fi
        if [ -f "$pjd_pkg_rcpt" ] && [ ! -L "$pjd_pkg_rcpt" ] && [ -r "$pjd_pkg_rcpt" ]; then
            pjd_rec_pver=$(receipt_value "$pjd_pkg_rcpt" "component:${pjd_pcomp}" package_version 2>/dev/null || true)
            if [ -n "$pjd_rec_pver" ] && package_candidate_is_older "$pjd_rec_pver" "$pjd_package_version"; then
                report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_package_version" "$pjd_rec_pver" "--version")"
            fi
        fi
    done

    pjd_role=""
    case " $TREE_SELECTED_COMPONENTS " in
        *" journal "*) pjd_role=journal ;;
        *" cli "*) pjd_role=cli ;;
    esac
    if [ -n "$pjd_role" ]; then
        if [ "$STANDALONE_MOVE" -eq 1 ] && [ -n "$STANDALONE_VERSION" ]; then
            if semver_is_older "$pjd_version" "$STANDALONE_VERSION"; then
                report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_version" "$STANDALONE_VERSION" "--version")"
            fi
        else
            TREE_JOURNAL_VERSION=""
            tree_component_authority "$pjd_role" complete
            if [ -n "$TREE_JOURNAL_VERSION" ] && semver_is_older "$pjd_version" "$TREE_JOURNAL_VERSION"; then
                report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_version" "$TREE_JOURNAL_VERSION" "--version")"
            fi
        fi
        pjd_native_jver=$(plain_receipt_value "${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt" journal_version 2>/dev/null || true)
        if [ -n "$pjd_native_jver" ] && semver_is_older "$pjd_version" "$pjd_native_jver"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_version" "$pjd_native_jver" "--version")"
        fi
    elif [ "$PQ_ACTIVE" -eq 1 ] && [ -f "$pjd_tree_rcpt" ] && [ ! -L "$pjd_tree_rcpt" ] && [ -r "$pjd_tree_rcpt" ]; then
        for pjd_rec_role in journal cli; do
            pjd_rec_jver=$(receipt_value "$pjd_tree_rcpt" "component:${pjd_rec_role}" version 2>/dev/null || true)
            if [ -n "$pjd_rec_jver" ] && semver_is_older "$pjd_version" "$pjd_rec_jver"; then
                report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_version" "$pjd_rec_jver" "--version")"
            fi
        done
    fi

    pjd_check_desktop=0
    case " $TREE_SELECTED_COMPONENTS " in
        *" desktop "*) pjd_check_desktop=1 ;;
    esac
    if [ "$PQ_ACTIVE" -eq 1 ]; then
        pjd_check_desktop=1
    fi
    if [ "$pjd_check_desktop" -eq 1 ] && [ -n "$pjd_desktop_version" ] \
        && [ -f "$pjd_tree_rcpt" ] && [ ! -L "$pjd_tree_rcpt" ] && [ -r "$pjd_tree_rcpt" ]; then
        pjd_inst_dver=$(receipt_value "$pjd_tree_rcpt" component:desktop version 2>/dev/null || true)
        if [ -n "$pjd_inst_dver" ] && semver_is_older "$pjd_desktop_version" "$pjd_inst_dver"; then
            report_exit refusal downgrade-refused "$(solstone_msg 143 "$pjd_desktop_version" "$pjd_inst_dver" "--version")"
        fi
    fi
}

record_pointer_state() {
    rp_name="$1"
    rp_path="$2"
    rp_state_dir="${SCRATCH_DIR}/pointer-rollback"
    mkdir -p "$rp_state_dir" || report_exit "refusal" "target-write-failed" "$(solstone_msg 104)"
    if [ -L "$rp_path" ]; then
        {
            printf "symlink\n"
            readlink "$rp_path"
        } > "${rp_state_dir}/${rp_name}" || report_exit "refusal" "target-read-failed" "$(solstone_msg 83 "$rp_path")"
    elif [ -e "$rp_path" ]; then
        printf "other\n" > "${rp_state_dir}/${rp_name}" || report_exit "refusal" "target-read-failed" "$(solstone_msg 82 "$rp_path")"
    else
        printf "absent\n" > "${rp_state_dir}/${rp_name}" || report_exit "refusal" "target-read-failed" "$(solstone_msg 81 "$rp_path")"
    fi
}

restore_pointer_state() {
    rs_name="$1"
    rs_path="$2"
    rs_state="${SCRATCH_DIR}/pointer-rollback/${rs_name}"
    [ -f "$rs_state" ] || return 0
    rs_kind=$(sed -n '1p' "$rs_state")
    case "$rs_kind" in
        symlink)
            rs_target=$(sed -n '2p' "$rs_state")
            rs_tmp="${rs_path}.rollback.$$"
            ln -s "$rs_target" "$rs_tmp" || return 1
            mv -Tf "$rs_tmp" "$rs_path" || {
                rm -f "$rs_tmp" 2>/dev/null || true
                return 1
            }
            ;;
        absent)
            if [ -L "$rs_path" ]; then
                rm -f "$rs_path" || return 1
            elif [ -e "$rs_path" ]; then
                return 1
            fi
            ;;
        other)
            [ -e "$rs_path" ] && [ ! -L "$rs_path" ] || return 1
            ;;
        *) return 1 ;;
    esac
    return 0
}

rollback_tree_pointers() {
    rb_failed=0
    for rb_comp in desktop tmux; do
        rb_exec_name=$(cat "${SCRATCH_DIR}/manifest/components/${rb_comp}/arches/${HOST_ARCH}/tree/executable/name" 2>/dev/null || true)
        [ -n "$rb_exec_name" ] || continue
        restore_pointer_state "${rb_comp}.public" "${OPT_PREFIX}/bin/${rb_exec_name}" || rb_failed=1
        restore_pointer_state "${rb_comp}.current" "${OPT_PREFIX}/opt/solstone/${rb_comp}/current" || rb_failed=1
    done
    [ "$rb_failed" -eq 0 ]
}

record_handler_path_state() {
    rhps_path="${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env"
    rhps_dir="${SCRATCH_DIR}/handler-rollback"
    mkdir -p "$rhps_dir" || report_exit "refusal" "target-write-failed" "$(solstone_msg 98)"
    if [ -L "$rhps_path" ]; then
        {
            printf "symlink\n"
            readlink "$rhps_path"
        } > "${rhps_dir}/path-state" || report_exit "refusal" "target-read-failed" "$(solstone_msg 84 "PATH")"
    elif [ -f "$rhps_path" ]; then
        printf "regular\n" > "${rhps_dir}/path-state" \
            || report_exit "refusal" "target-read-failed" "$(solstone_msg 84 "PATH")"
        cp "$rhps_path" "${rhps_dir}/path-content" \
            || report_exit "refusal" "target-read-failed" "$(solstone_msg 84 "PATH")"
    elif [ -e "$rhps_path" ]; then
        printf "other\n" > "${rhps_dir}/path-state" \
            || report_exit "refusal" "target-read-failed" "$(solstone_msg 84 "PATH")"
    else
        printf "absent\n" > "${rhps_dir}/path-state" \
            || report_exit "refusal" "target-read-failed" "$(solstone_msg 84 "PATH")"
    fi
}

restore_handler_path_state() {
    rhps_path="${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env"
    rhps_state="${SCRATCH_DIR}/handler-rollback/path-state"
    [ -f "$rhps_state" ] || return 0
    rhps_kind=$(sed -n '1p' "$rhps_state")
    case "$rhps_kind" in
        regular)
            [ ! -L "$rhps_path" ] || return 1
            mkdir -p "$(dirname "$rhps_path")" || return 1
            cp "${SCRATCH_DIR}/handler-rollback/path-content" "$rhps_path" || return 1
            ;;
        symlink)
            rhps_target=$(sed -n '2p' "$rhps_state")
            mkdir -p "$(dirname "$rhps_path")" || return 1
            rm -f "$rhps_path" || return 1
            ln -s "$rhps_target" "$rhps_path" || return 1
            ;;
        absent)
            if [ -L "$rhps_path" ] || [ -f "$rhps_path" ]; then rm -f "$rhps_path" || return 1; fi
            [ ! -e "$rhps_path" ] || return 1
            ;;
        other) [ -e "$rhps_path" ] && [ ! -f "$rhps_path" ] && [ ! -L "$rhps_path" ] || return 1 ;;
        *) return 1 ;;
    esac
}

record_prior_service_policy() {
    rpsp_component="$1"
    rpsp_receipt="$2"
    rpsp_dir="${SCRATCH_DIR}/handler-rollback"
    mkdir -p "$rpsp_dir" || report_exit "refusal" "target-write-failed" "$(solstone_msg 98)"
    if [ -f "$rpsp_receipt" ] \
        && receipt_value "$rpsp_receipt" "component:${rpsp_component}" role >/dev/null 2>&1; then
        rpsp_policy=$(receipt_value "$rpsp_receipt" "component:${rpsp_component}" no_start 2>/dev/null) \
            || report_exit "refusal" "ownership-unknown" "$(solstone_msg 457 "$rpsp_component")"
        case "$rpsp_policy" in 0|1) ;; *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 455 "$rpsp_component")" ;; esac
        printf '%s\n' "$rpsp_policy" > "${rpsp_dir}/prior-${rpsp_component}" \
            || report_exit "refusal" "target-write-failed" "$(solstone_msg 108)"
    else
        printf 'absent\n' > "${rpsp_dir}/prior-${rpsp_component}" \
            || report_exit "refusal" "target-write-failed" "$(solstone_msg 108)"
    fi
}

rollback_tree_handlers() {
    rth_failed=0
    for rth_component in tmux desktop; do
        rth_attempted="${SCRATCH_DIR}/handler-rollback/attempted-${rth_component}"
        if [ -f "$rth_attempted" ]; then
            rth_new_binary=$(cat "$rth_attempted")
            "$rth_new_binary" uninstall-service >&2 || rth_failed=1
        fi
    done
    rollback_tree_pointers || rth_failed=1
    restore_handler_path_state || rth_failed=1
    for rth_component in desktop tmux; do
        rth_prior="${SCRATCH_DIR}/handler-rollback/prior-${rth_component}"
        [ -f "${SCRATCH_DIR}/handler-rollback/attempted-${rth_component}" ] || continue
        [ -f "$rth_prior" ] || continue
        [ "$(cat "$rth_prior")" = "0" ] || continue
        case "$rth_component" in desktop) rth_name="solstone-linux" ;; tmux) rth_name="solstone-tmux" ;; esac
        rth_old_binary="${OPT_PREFIX}/bin/${rth_name}"
        if [ ! -x "$rth_old_binary" ] || ! "$rth_old_binary" install-service >&2; then
            rth_failed=1
        fi
    done
    [ "$rth_failed" -eq 0 ]
}

tree_mutation_failure() {
    report_exit refusal "$1" "$2"
}

tree_receipt_failure() {
    report_exit refusal receipt-write-failed "$1"
}

handler_state_matches() {
    hs_component="$1"
    hs_public_path="$2"
    hs_config_home="${XDG_CONFIG_HOME:-$HOME/.config}"

    : "${hs_component}" "${hs_public_path}"

    if [ "$OPT_NO_PATH" -eq 0 ]; then
        hs_env="${hs_config_home}/solstone/env"
        hs_expected_env="${SCRATCH_DIR}/expected.env"
        cat > "$hs_expected_env" <<EOF
### SOLSTONE-PLATFORM-MANAGED: platform-v1-path ###
case ":\${PATH}:" in
    *:"${OPT_PREFIX}/bin":*) ;;
    *) export PATH="${OPT_PREFIX}/bin:\${PATH}" ;;
esac
EOF
        cmp -s "$hs_env" "$hs_expected_env" || return 1
    fi
    return 0
}

global_receipt_matches_current() {
    gr_receipt="$1"
    gr_verification=$(current_receipt_verification)
    [ "$(receipt_value "$gr_receipt" solstone schema_version 2>/dev/null || true)" = "1" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone platform_version 2>/dev/null || true)" = "$RESOLVED_VERSION" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone lane 2>/dev/null || true)" = "$OPT_LANE" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone origin 2>/dev/null || true)" = "$OPT_ORIGIN" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone route 2>/dev/null || true)" = "tree" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone prefix 2>/dev/null || true)" = "$OPT_PREFIX" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone arch 2>/dev/null || true)" = "$HOST_ARCH" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone verification 2>/dev/null || true)" = "$gr_verification" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone installer_revision 2>/dev/null || true)" = "$INSTALLER_REVISION" ] || return 1
    [ "$(receipt_value "$gr_receipt" solstone phase 2>/dev/null || true)" = "complete" ] || return 1
    return 0
}

app_tree_relpath_valid() {
    atr_role="$1" atr_version="$2" atr_arch="$3" atr_name="$4" atr_rel="$5"
    case "$atr_version" in ''|*[!A-Za-z0-9.+-]*) return 1 ;; esac
    case "$atr_arch" in x86_64|aarch64) ;; *) return 1 ;; esac
    case "$atr_rel" in
        "bin/${atr_name}"|"usr/bin/${atr_name}"|"${atr_name}") return 0 ;;
        "solstone-linux-${atr_version}-linux-${atr_arch}/bin/${atr_name}") [ "$atr_role" = desktop ] ;;
        *) return 1 ;;
    esac
}

app_tree_path_unlinked() {
    atp_root="$1" atp_rel="$2"
    [ ! -L "$atp_root" ] || return 1
    while :; do
        atp_part=${atp_rel%%/*}
        atp_root="${atp_root}/${atp_part}"
        [ ! -L "$atp_root" ] || return 1
        case "$atp_rel" in */*) atp_rel=${atp_rel#*/} ;; *) return 0 ;; esac
    done
}

tree_component_converged() {
    tc_component="$1"
    tc_manifest_dir="$2"
    tc_receipt="$3"
    [ -f "$tc_receipt" ] || return 1

    tc_verification=$(current_receipt_verification)
    [ "$(receipt_value "$tc_receipt" solstone schema_version 2>/dev/null || true)" = "1" ] || return 1
    [ "$(receipt_value "$tc_receipt" solstone route 2>/dev/null || true)" = "tree" ] || return 1
    [ "$(receipt_value "$tc_receipt" solstone prefix 2>/dev/null || true)" = "$OPT_PREFIX" ] || return 1
    [ "$(receipt_value "$tc_receipt" solstone arch 2>/dev/null || true)" = "$HOST_ARCH" ] || return 1
    [ "$(receipt_value "$tc_receipt" solstone phase 2>/dev/null || true)" = "complete" ] || return 1

    tc_section="component:${tc_component}"
    tc_version=$(cat "${tc_manifest_dir}/components/${tc_component}/version")
    tc_expected_sha=$(cat "${tc_manifest_dir}/components/${tc_component}/arches/${HOST_ARCH}/tree/executable/sha256")
    tc_archive_sha=$(cat "${tc_manifest_dir}/components/${tc_component}/arches/${HOST_ARCH}/tree/sha256")
    if [ "$tc_component" = desktop ]; then
        [ "$(receipt_value "$tc_receipt" "$tc_section" archive_sha256 2>/dev/null || true)" = "$tc_archive_sha" ] || return 1
    fi
    tc_digest12=$(printf "%s" "$tc_archive_sha" | cut -c1-12)
    tc_current_target="${tc_version}-${tc_digest12}"
    tc_exec_name=$(cat "${tc_manifest_dir}/components/${tc_component}/arches/${HOST_ARCH}/tree/executable/name")
    tc_current="${OPT_PREFIX}/opt/solstone/${tc_component}/current"
    tc_public="${OPT_PREFIX}/bin/${tc_exec_name}"
    tc_rel=$(receipt_value "$tc_receipt" "$tc_section" executable_relpath 2>/dev/null || true)
    app_tree_relpath_valid "$tc_component" "$tc_version" "$HOST_ARCH" "$tc_exec_name" "$tc_rel" || return 1
    app_tree_path_unlinked "${OPT_PREFIX}/opt/solstone/${tc_component}/${tc_current_target}" "$tc_rel" || return 1

    [ "$(receipt_value "$tc_receipt" "$tc_section" role 2>/dev/null || true)" = "$tc_component" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" lane 2>/dev/null || true)" = "$OPT_LANE" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" origin 2>/dev/null || true)" = "$OPT_ORIGIN" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" route 2>/dev/null || true)" = "tree" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" prefix 2>/dev/null || true)" = "$OPT_PREFIX" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" arch 2>/dev/null || true)" = "$HOST_ARCH" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" version 2>/dev/null || true)" = "$tc_version" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" status 2>/dev/null || true)" = "installed" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" executable_sha256 2>/dev/null || true)" = "$tc_expected_sha" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" current 2>/dev/null || true)" = "$tc_current" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" public_path 2>/dev/null || true)" = "$tc_public" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" current_target 2>/dev/null || true)" = "$tc_current_target" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" verification 2>/dev/null || true)" = "$tc_verification" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" installer_revision 2>/dev/null || true)" = "$INSTALLER_REVISION" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" no_start 2>/dev/null || true)" = "$OPT_NO_START" ] || return 1
    [ "$(receipt_value "$tc_receipt" "$tc_section" no_path 2>/dev/null || true)" = "$OPT_NO_PATH" ] || return 1
    [ -L "$tc_current" ] && [ "$(readlink "$tc_current")" = "$tc_current_target" ] || return 1
    [ -L "$tc_public" ] && [ "$(readlink "$tc_public")" = "${tc_current}/${tc_rel}" ] || return 1
    tc_exec="${tc_current}/${tc_rel}"
    [ -x "$tc_exec" ] || return 1
    tc_actual_sha=$(sha256sum "$tc_exec" | awk '{print $1}')
    [ "$tc_actual_sha" = "$tc_expected_sha" ] || return 1
    tc_version_output=$("$tc_exec" --version 2>/dev/null || true)
    printf "%s\n" "$tc_version_output" | awk -v wanted="$tc_version" '
        {
            normalized = $0
            gsub(/[^0-9.]+/, " ", normalized)
            count = split(normalized, parts, /[[:space:]]+/)
            for (i = 1; i <= count; i++) if (parts[i] == wanted) found = 1
        }
        END { exit !found }
    ' || return 1
    handler_state_matches "$tc_component" "$tc_public" || return 1
    return 0
}

plain_receipt_value() {
    prv_file="$1"
    prv_key="$2"
    awk -v key="$prv_key" '
        index($0, key "=") == 1 { count++; value = substr($0, length(key) + 2) }
        END { if (count != 1) exit 1; print value }
    ' "$prv_file"
}

tree_receipt_path() {
    if [ "$TEST_SEAM" -eq 1 ] && [ -z "${XDG_DATA_HOME:-}" ]; then
        printf '%s\n' "${OPT_PREFIX}/.solstone-platform/install.conf"
    else
        printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/solstone/install.conf"
    fi
}

legacy_v1_launcher() {
    lvl_path="$1"
    [ -f "$lvl_path" ] && [ -r "$lvl_path" ] || return 1
    lvl_first=$(head -n 1 "$lvl_path" 2>/dev/null) || return 1
    case "$lvl_first" in
        '#!/'*python*) return 0 ;;
    esac
    grep -Eq '^# managed-version: [1-7]$' "$lvl_path" 2>/dev/null
}

tree_state_present() {
    tsp_component="$1"
    case "$tsp_component" in
        journal|cli)
            [ -e "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" ] || [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" ] \
                || [ -e "${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt" ] || [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt" ] \
                || { { [ -e "${OPT_PREFIX}/bin/journal" ] || [ -L "${OPT_PREFIX}/bin/journal" ]; } \
                    && ! legacy_v1_launcher "${OPT_PREFIX}/bin/journal"; }
            ;;
        desktop|tmux)
            tsp_name=$(cat "${manifest_dir}/components/${tsp_component}/arches/${HOST_ARCH}/tree/executable/name" 2>/dev/null || true)
            [ -e "${OPT_PREFIX}/opt/solstone/${tsp_component}" ] || [ -L "${OPT_PREFIX}/opt/solstone/${tsp_component}" ] \
                || { [ -n "$tsp_name" ] && { [ -e "${OPT_PREFIX}/bin/${tsp_name}" ] || [ -L "${OPT_PREFIX}/bin/${tsp_name}" ]; }; }
            ;;
        *) return 1 ;;
    esac
}

tree_component_authority() {
    tca_component="$1"
    tca_mode="$2"
    tca_required=3
    TREE_CLAIM=0
    TREE_STATE_PRESENT=0
    TREE_JOURNAL_VERSION=""
    tree_state_present "$tca_component" && TREE_STATE_PRESENT=1
    if [ "$STANDALONE_MOVE" -eq 1 ] && [ "$tca_component" = "$STANDALONE_ROLE" ]; then
        TREE_CLAIM=1
        TREE_STATE_PRESENT=1
        TREE_JOURNAL_VERSION="$STANDALONE_VERSION"
        return 0
    fi
    tca_receipt=$(tree_receipt_path)
    if [ ! -e "$tca_receipt" ] && [ ! -L "$tca_receipt" ]; then
        return 0
    fi
    if [ -L "$tca_receipt" ] || [ ! -f "$tca_receipt" ] || [ ! -r "$tca_receipt" ]; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 459)"
    fi
    if ! tca_role=$(receipt_value "$tca_receipt" "component:${tca_component}" role 2>/dev/null); then
        return 0
    fi
    TREE_CLAIM=1
    tca_route=$(receipt_value "$tca_receipt" "component:${tca_component}" route 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
    tca_prefix=$(receipt_value "$tca_receipt" "component:${tca_component}" prefix 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
    tca_arch=$(receipt_value "$tca_receipt" "component:${tca_component}" arch 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
    tca_version=$(receipt_value "$tca_receipt" "component:${tca_component}" version 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
    tca_status=$(receipt_value "$tca_receipt" "component:${tca_component}" status 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
    tca_versions="$tca_version"
    case "$tca_status:$tca_component" in
        installed:*) ;;
        pending:journal|pending:cli)
            tca_prior=$(receipt_value "$tca_receipt" "component:${tca_component}" prior_version 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
            [ -z "$tca_prior" ] || tca_versions="$tca_versions $tca_prior"
            ;;
        *) tca_status=invalid ;;
    esac
    tca_owned_prefix="$OPT_PREFIX"
    case "$tca_component" in journal|cli) tca_owned_prefix="${JOURNAL_PREFIX:-$OPT_PREFIX}" ;; esac
    if [ "$tca_role" != "$tca_component" ] || [ "$tca_route" != "tree" ] \
        || [ "$tca_prefix" != "$tca_owned_prefix" ] || [ "$tca_arch" != "$HOST_ARCH" ] \
        || [ "$tca_status" = invalid ] || [ -z "$tca_version" ]; then
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
    fi

    case "$tca_component" in
        journal|cli)
            [ "$tca_status" != pending ] || tca_required=0
            tca_native="${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt"
            tca_current="${JOURNAL_PREFIX:-$OPT_PREFIX}/current"
            tca_public="${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin/solstone"
            if [ ! -e "$tca_public" ] && [ ! -L "$tca_public" ]; then
                tca_public="${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin/journal"
            fi
            tca_native_version=""
            tca_entry=""
            tca_present=0
            for tca_path in "$tca_native" "$tca_current" "$tca_public"; do
                if [ -e "$tca_path" ] || [ -L "$tca_path" ]; then
                    tca_present=$((tca_present + 1))
                fi
            done
            if [ -e "$tca_native" ] || [ -L "$tca_native" ]; then
                if [ ! -f "$tca_native" ] || [ -L "$tca_native" ] || [ ! -r "$tca_native" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 229)"
                fi
                tca_native_version=$(plain_receipt_value "$tca_native" journal_version 2>/dev/null || true)
                if [ "$(plain_receipt_value "$tca_native" route 2>/dev/null || true)" != "tree" ] \
                    || [ "$(plain_receipt_value "$tca_native" role 2>/dev/null || true)" != "$tca_component" ] \
                    || ! case " $tca_versions " in *" $tca_native_version "*) [ -n "$tca_native_version" ] ;; *) false ;; esac; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 229)"
                fi
            fi
            if [ -e "$tca_current" ] || [ -L "$tca_current" ]; then
                [ -L "$tca_current" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 225)"
                tca_link=$(readlink "$tca_current") || report_exit "refusal" "ownership-unknown" "$(solstone_msg 226)"
                case "$tca_link" in versions/*) ;; *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 227)" ;; esac
                tca_entry=${tca_link#versions/}
                case "$tca_entry" in ''|.|..|*/*) report_exit refusal ownership-unknown "$(solstone_msg 227)" ;; esac
                if [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/versions" ] || [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/${tca_link}" ] \
                    || [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/${tca_link}/bin" ] || [ -L "$tca_public" ]; then
                    report_exit refusal ownership-unknown "$(solstone_msg 241)"
                fi
                if [ ! -d "${JOURNAL_PREFIX:-$OPT_PREFIX}/${tca_link}" ] && [ "$tca_mode" != "removal" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 228)"
                fi
            fi
            if [ -e "$tca_public" ] || [ -L "$tca_public" ]; then
                [ -x "$tca_public" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 231)"
                tca_entry_version=${tca_entry%%-*}
                case " $tca_versions " in
                    *" $tca_entry_version "*) TREE_JOURNAL_VERSION="$tca_entry_version" ;;
                    *) TREE_JOURNAL_VERSION="$tca_native_version" ;;
                esac
                if [ "$(installed_journal_command "$TREE_JOURNAL_VERSION")" != journal ]; then
                    tca_canonical="${tca_public%/*}/solstone"
                    if [ ! -x "$tca_canonical" ] || [ -L "$tca_canonical" ]; then
                        report_exit refusal ownership-unknown "$(solstone_msg 224)"
                    fi
                fi
                if [ "$(plain_receipt_value "$tca_native" signature_verification 2>/dev/null || true)" != skipped ]; then
                    tca_output=$(run_installed_journal "${tca_public%/*}" "$TREE_JOURNAL_VERSION" --version 2>/dev/null || run_installed_journal "${tca_public%/*}" "$TREE_JOURNAL_VERSION" 2>/dev/null || true)
                    printf '%s\n' "$tca_output" | awk -v wanted=" $tca_versions " '{ for (i=1; i<=NF; i++) if (index(wanted, " " $i " ")) found=1 } END { exit !found }' \
                        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 232)"
                elif [ "$tca_mode" = removal ]; then
                    report_exit refusal signature-invalid "$(solstone_msg 482)"
                fi
            fi
            ;;
        desktop|tmux)
            tca_current=$(receipt_value "$tca_receipt" "component:${tca_component}" current 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
            tca_target=$(receipt_value "$tca_receipt" "component:${tca_component}" current_target 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
            tca_public=$(receipt_value "$tca_receipt" "component:${tca_component}" public_path 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
            tca_rel=$(receipt_value "$tca_receipt" "component:${tca_component}" executable_relpath 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
            tca_sha=$(receipt_value "$tca_receipt" "component:${tca_component}" executable_sha256 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
            if [ "${catalogue_has_tmux:-1}" -eq 0 ] && [ "$tca_component" = "tmux" ]; then
                tca_name=$(basename "$tca_public")
            else
                tca_name=$(cat "${manifest_dir}/components/${tca_component}/arches/${HOST_ARCH}/tree/executable/name")
            fi
            tca_root="${OPT_PREFIX}/opt/solstone/${tca_component}"
            case "$tca_target" in ''|*/*|.|..) report_exit "refusal" "ownership-unknown" "$(solstone_msg 453 "$tca_component")" ;; esac
            app_tree_relpath_valid "$tca_component" "$tca_version" "$tca_arch" "$tca_name" "$tca_rel" \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            if [ "$tca_current" != "${tca_root}/current" ] || [ "$tca_public" != "${OPT_PREFIX}/bin/${tca_name}" ]; then
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 458 "$tca_component")"
            fi
            tca_dest="${tca_root}/${tca_target}"
            tca_exec="${tca_dest}/${tca_rel}"
            app_tree_path_unlinked "$tca_dest" "$tca_rel" \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 150 "$tca_component")"
            tca_present=0
            for tca_path in "$tca_current" "$tca_public" "$tca_dest" "$tca_exec"; do
                if [ -e "$tca_path" ] || [ -L "$tca_path" ]; then tca_present=$((tca_present + 1)); fi
            done
            if [ -e "$tca_current" ] || [ -L "$tca_current" ]; then
                if [ ! -L "$tca_current" ] || [ "$(readlink "$tca_current")" != "$tca_target" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 120 "$tca_component")"
                fi
            fi
            if [ -e "$tca_dest" ] || [ -L "$tca_dest" ]; then
                if [ ! -d "$tca_dest" ] || [ -L "$tca_dest" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 324 "$tca_component")"
                fi
            fi
            if [ -e "$tca_public" ] || [ -L "$tca_public" ]; then
                if [ ! -L "$tca_public" ] || [ "$(readlink "$tca_public")" != "${tca_current}/${tca_rel}" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 331 "$tca_component")"
                fi
            fi
            if [ -e "$tca_exec" ] || [ -L "$tca_exec" ]; then
                if [ ! -f "$tca_exec" ] || [ -L "$tca_exec" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 150 "$tca_component")"
                fi
                [ "$(sha256sum "$tca_exec" | awk '{print $1}')" = "$tca_sha" ] \
                    || report_exit "refusal" "ownership-unknown" "$(solstone_msg 149 "$tca_component")"
            fi
            tca_required=4
            ;;
    esac
    if [ "$tca_mode" = "complete" ] && [ "$tca_present" -lt "$tca_required" ]; then
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 463 "$tca_component")"
    fi
    [ "$tca_present" -eq 0 ] && TREE_STATE_PRESENT=0 || TREE_STATE_PRESENT=1
}

resolve_journal_prefix() {
    JOURNAL_PREFIX="$OPT_PREFIX"
    rjpx_receipt=$(tree_receipt_path)
    [ -f "$rjpx_receipt" ] && [ ! -L "$rjpx_receipt" ] && [ -r "$rjpx_receipt" ] || return 0
    for rjpx_role in journal cli; do
        rjpx_prefix=$(receipt_value "$rjpx_receipt" "component:${rjpx_role}" prefix 2>/dev/null) || continue
        if [ "$rjpx_prefix" = "$STANDALONE_PREFIX" ]; then
            JOURNAL_PREFIX="$STANDALONE_PREFIX"
        fi
    done
}

tree_receipt_records_journal() {
    trrj_receipt=$(tree_receipt_path)
    [ -f "$trrj_receipt" ] || return 1
    receipt_value "$trrj_receipt" component:journal role >/dev/null 2>&1 \
        || receipt_value "$trrj_receipt" component:cli role >/dev/null 2>&1
}

standalone_receipt_present() {
    [ -e "${STANDALONE_PREFIX}/install-receipt" ] || [ -L "${STANDALONE_PREFIX}/install-receipt" ]
}

standalone_refuse() {
    report_exit refusal standalone-unverified "$(solstone_msg 387 "$STANDALONE_PREFIX" "$1" "https://github.com/solpbc/solstone/blob/main/INSTALL.md")"
}

detect_standalone_journal() {
    dsj_wanted="$1"
    dsj_prefix="$STANDALONE_PREFIX"
    dsj_receipt="${dsj_prefix}/install-receipt"
    if [ -L "$dsj_receipt" ] || [ ! -f "$dsj_receipt" ] || [ ! -r "$dsj_receipt" ]; then
        standalone_refuse "$(solstone_msg 210)"
    fi
    [ "$(wc -c < "$dsj_receipt" | tr -d '[:space:]')" -le 4096 ] || standalone_refuse "$(solstone_msg 212)"
    for dsj_key in schema_version journal_version lane origin route signature_verification role service_policy setup_status; do
        plain_receipt_value "$dsj_receipt" "$dsj_key" >/dev/null 2>&1 \
            || standalone_refuse "$(solstone_msg 209 "$dsj_key")"
    done
    dsj_version=$(plain_receipt_value "$dsj_receipt" journal_version)
    dsj_lane=$(plain_receipt_value "$dsj_receipt" lane)
    dsj_role=$(plain_receipt_value "$dsj_receipt" role)
    dsj_signature=$(plain_receipt_value "$dsj_receipt" signature_verification)
    dsj_policy=$(plain_receipt_value "$dsj_receipt" service_policy)
    dsj_setup=$(plain_receipt_value "$dsj_receipt" setup_status)
    [ "$(plain_receipt_value "$dsj_receipt" schema_version)" = 1 ] || standalone_refuse "$(solstone_msg 208)"
    [ "$(plain_receipt_value "$dsj_receipt" route)" = tree ] || standalone_refuse "$(solstone_msg 211)"
    [ "$(plain_receipt_value "$dsj_receipt" origin)" = "$OPT_ORIGIN" ] || standalone_refuse "$(solstone_msg 204 "$OPT_ORIGIN")"
    case "$dsj_signature" in verified|skipped) ;; *) standalone_refuse "$(solstone_msg 207)" ;; esac
    case "$dsj_role:$dsj_setup:$dsj_policy" in
        journal:complete:start|journal:complete:no-start|journal:pending:start|journal:pending:no-start|journal:pending:none|cli:not-applicable:none) ;;
        *) standalone_refuse "$(solstone_msg 214)" ;;
    esac
    is_canonical_version "$dsj_version" || standalone_refuse "$(solstone_msg 213)"
    case "$dsj_lane" in
        release|staging|dev) ;;
        *) standalone_refuse "$(solstone_msg 215)" ;;
    esac
    if [ "$dsj_lane" != "$OPT_LANE" ] && [ "$OPT_LANE_EXPLICIT" -eq 0 ]; then
        report_exit refusal lane-mismatch "$(solstone_msg 388 "$dsj_prefix" "$dsj_lane" "--lane" "$dsj_lane")"
    fi
    if [ -n "$dsj_wanted" ] && [ "$dsj_wanted" != "$dsj_role" ]; then
        report_exit refusal role-conflict "$(solstone_msg 389 "$dsj_prefix" "$dsj_role" "--components" "$dsj_role")"
    fi
    if [ -L "${dsj_prefix}/versions" ] || [ ! -d "${dsj_prefix}/versions" ] || [ ! -L "${dsj_prefix}/current" ]; then
        standalone_refuse "$(solstone_msg 218)"
    fi
    dsj_link=$(readlink "${dsj_prefix}/current") || standalone_refuse "$(solstone_msg 205)"
    case "$dsj_link" in versions/*) ;; *) standalone_refuse "$(solstone_msg 206)" ;; esac
    dsj_entry=${dsj_link#versions/}
    case "$dsj_entry" in ''|.|..|*/*) standalone_refuse "$(solstone_msg 206)" ;; esac
    dsj_dest="${dsj_prefix}/versions/${dsj_entry}"
    if [ -L "$dsj_dest" ] || [ ! -d "$dsj_dest" ] || [ -L "${dsj_dest}/bin" ]; then
        standalone_refuse "$(solstone_msg 413)"
    fi
    for dsj_file in .release .archive-sha256; do
        if [ -L "${dsj_dest}/${dsj_file}" ] || [ ! -f "${dsj_dest}/${dsj_file}" ]; then
            standalone_refuse "$(solstone_msg 412 "$dsj_file")"
        fi
    done
    dsj_digest=$(cat "${dsj_dest}/.archive-sha256")
    case "$dsj_digest" in *[!0123456789abcdef]*|'') standalone_refuse "$(solstone_msg 411)" ;; esac
    [ "${#dsj_digest}" -eq 64 ] || standalone_refuse "$(solstone_msg 411)"
    [ "$dsj_entry" = "${dsj_version}-$(printf '%s' "$dsj_digest" | cut -c1-12)" ] \
        || standalone_refuse "$(solstone_msg 409)"
    [ "$(plain_receipt_value "${dsj_dest}/.release" version 2>/dev/null || true)" = "$dsj_version" ] \
        || standalone_refuse "$(solstone_msg 410)"
    dsj_launcher=$(installed_journal_launcher "$dsj_version" "${dsj_dest}/bin")
    if [ -L "$dsj_launcher" ] || [ ! -f "$dsj_launcher" ] || [ ! -x "$dsj_launcher" ]; then
        standalone_refuse "$(solstone_msg 217)"
    fi
    if [ "$dsj_signature" = verified ]; then
        dsj_output=$(run_installed_journal "${dsj_dest}/bin" "$dsj_version" --version 2>/dev/null || true)
        printf '%s\n' "$dsj_output" | awk -v wanted="$dsj_version" '{ for (i=1; i<=NF; i++) if ($i == wanted) found=1 } END { exit !found }' \
            || standalone_refuse "$(solstone_msg 216)"
    fi
    dsj_package=$(cat "${manifest_dir}/components/journal/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
    if [ -n "$dsj_package" ]; then
        package_probe_identity "$dsj_package" discover
        [ "$PPROBE_STATE" = ABSENT ] || standalone_refuse "$(solstone_msg 16)"
    fi
    dsj_bootstrap="${SCRATCH_DIR}/bootstrap.takeover.sh"
    dsj_boot_jver=$(cat "${manifest_dir}/components/journal/version")
    fetch_file_with_redirect_check "$(cat "${manifest_dir}/components/journal/provenance/bootstrap/url")" "$dsj_bootstrap"
    verify_pq_target "solstone-journal/${OPT_LANE}/${dsj_boot_jver}/solstone-journal-${dsj_boot_jver}-install.sh" "$dsj_bootstrap"
    verify_sha256 "$dsj_bootstrap" "$(cat "${manifest_dir}/components/journal/provenance/bootstrap/sha256")"
    if ! grep -Fqx 'BOOTSTRAP_PLATFORM_TAKEOVER=1' "$dsj_bootstrap"; then
        report_exit refusal standalone-install "$(solstone_msg 22 "https://updates.solstone.app/solstone-journal/install.sh" "--upgrade")"
    fi
    STANDALONE_MOVE=1
    STANDALONE_ROLE="$dsj_role"
    STANDALONE_VERSION="$dsj_version"
    JOURNAL_PREFIX="$dsj_prefix"
    [ "$dsj_policy" != no-start ] || STANDALONE_NO_START=1
    STANDALONE_NO_PATH=1
    dsj_profile="${SOLSTONE_PROFILE:-$HOME/.profile}"
    if [ -f "$dsj_profile" ] && grep -Fqx "PATH=\"${dsj_prefix}/current/bin\${PATH:+:\$PATH}\"" "$dsj_profile" 2>/dev/null; then
        STANDALONE_NO_PATH=0
    fi
}

package_receipt_path() {
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_ETC_ROOT:-}" ]; then
        printf '%s\n' "${SOLSTONE_ETC_ROOT}/solstone/install.conf"
    else
        printf '%s\n' "/etc/solstone/install.conf"
    fi
}

package_receipt_records_nothing() {
    prn_receipt="$1"
    [ -f "$prn_receipt" ] && [ ! -L "$prn_receipt" ] || return 1
    [ -s "$prn_receipt" ] || return 0
    [ -r "$prn_receipt" ] && [ "$(sed -n '1p' "$prn_receipt")" = "[solstone]" ] || return 1
    grep -q '^\[component:' "$prn_receipt"
    [ $? -eq 1 ]
}

package_route_tools() {
    case "$PKG_VARIANT" in
        deb) printf '%s\n' "dpkg-deb dpkg-query apt-get" ;;
        rpm)
            if command -v zypper >/dev/null 2>&1 && ! command -v dnf >/dev/null 2>&1; then
                printf '%s\n' "rpm zypper"
            else
                printf '%s\n' "rpm dnf"
            fi
            ;;
    esac
}

package_query_tool() {
    if [ "$PKG_VARIANT" = "deb" ]; then printf '%s\n' dpkg-query; else printf '%s\n' rpm; fi
}

package_tools_faked() {
    [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_REAL_PKG_PROBE:-0}" != 1 ]
}

package_probe_identity() {
    ppi_name="$1"
    ppi_mode="${2:-}"
    PPROBE_STATE="ABSENT"
    PPROBE_VERSION=""
    PPROBE_ARCH=""
    if package_tools_faked && [ -z "${SOLSTONE_FAKE_PKG_DB:-}" ]; then
        return 0
    fi
    if package_tools_faked && [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ]; then
        ppi_file="${SOLSTONE_FAKE_PKG_DB}/${PKG_VARIANT}/${ppi_name}"
        [ -e "$ppi_file" ] || return 0
        if [ ! -f "$ppi_file" ] || [ ! -r "$ppi_file" ]; then
            report_exit "refusal" "query-failed" "$(solstone_msg 78 "$ppi_name")"
        fi
        set -- $(sed -n '1p' "$ppi_file")
        if [ "$#" -ne 4 ] || { [ "$1" != "INSTALLED" ] && [ "$1" != "UNCONFIGURED" ]; } || [ "$2" != "$ppi_name" ]; then
            report_exit "refusal" "query-malformed" "$(solstone_msg 307 "$ppi_name")"
        fi
        PPROBE_STATE="$1"
        PPROBE_VERSION="$3"
        PPROBE_ARCH="$4"
        return 0
    fi
    if [ "$ppi_mode" = discover ] && ! command -v "$(package_query_tool)" >/dev/null 2>&1; then
        return 0
    fi
    if [ "$PKG_VARIANT" = "deb" ]; then
        command -v dpkg-query >/dev/null 2>&1 || report_exit "refusal" "query-unavailable" "$(solstone_msg 148 "dpkg-query")"
        if ppi_out=$(dpkg-query -W -f='${db:Status-Abbrev} ${Version} ${Architecture}\n' "$ppi_name" 2>/dev/null); then
            set -- $ppi_out
            if [ "$#" -ne 3 ]; then
                report_exit "refusal" "query-malformed" "$(solstone_msg 307 "$ppi_name")"
            fi
            case "$1" in
                ii) PPROBE_STATE=INSTALLED ;;
                iU|iF|iW|it) PPROBE_STATE=UNCONFIGURED ;;
                rc) return 0 ;;
                *) report_exit refusal query-malformed "$(solstone_msg 323 "$ppi_name" "dpkg --audit")" ;;
            esac
            PPROBE_VERSION="$2"
            PPROBE_ARCH="$3"
        else
            ppi_status=$?
            [ "$ppi_status" -eq 1 ] || report_exit "refusal" "query-failed" "$(solstone_msg 76 "$ppi_name")"
        fi
        return 0
    fi
    command -v rpm >/dev/null 2>&1 || report_exit "refusal" "query-unavailable" "$(solstone_msg 338 "rpm")"
    if ppi_out=$(rpm -q --qf '%{VERSION}-%{RELEASE} %{ARCH}\n' "$ppi_name" 2>/dev/null); then
        set -- $ppi_out
        [ "$#" -eq 2 ] || report_exit "refusal" "query-malformed" "$(solstone_msg 307 "$ppi_name")"
        PPROBE_STATE="INSTALLED"
        PPROBE_VERSION="$1"
        PPROBE_ARCH="$2"
    else
        ppi_status=$?
        [ "$ppi_status" -eq 1 ] || report_exit "refusal" "query-failed" "$(solstone_msg 76 "$ppi_name")"
    fi
}

package_file_list() {
    pfl_name="$1"
    if package_tools_faked; then
        [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ] && [ -f "${SOLSTONE_FAKE_PKG_DB}/${PKG_VARIANT}/${pfl_name}.files" ] || return 1
        cat "${SOLSTONE_FAKE_PKG_DB}/${PKG_VARIANT}/${pfl_name}.files"
        return
    fi
    if [ "$PKG_VARIANT" = deb ]; then
        dpkg-query -L "$pfl_name" 2>/dev/null
    else
        rpm -q --qf '[%{FILESTATES:fstate} %{FILENAMES}\n]' "$pfl_name" 2>/dev/null \
            | sed -e 's/^not installed /- /' -e 's/^[a-z][a-z ]* \//\//'
    fi
}

dpkg_path_excluded() {
    dpe_path="$1"
    dpe_excluded=1
    for dpe_cfg in /etc/dpkg/dpkg.cfg /etc/dpkg/dpkg.cfg.d/*; do
        [ -f "$dpe_cfg" ] || continue
        while IFS= read -r dpe_line || [ -n "$dpe_line" ]; do
            case "$dpe_line" in
                path-exclude=*)
                    case "$dpe_path" in ${dpe_line#path-exclude=}) dpe_excluded=0 ;; esac ;;
                path-include=*)
                    case "$dpe_path" in ${dpe_line#path-include=}) dpe_excluded=1 ;; esac ;;
            esac
        done < "$dpe_cfg"
    done
    return "$dpe_excluded"
}

adopt_refuse() {
    report_exit refusal "$1" "$(solstone_msg 418 "$2")"
}

authenticate_installed_package() {
    aip_component="$1"
    aip_key="$aip_component"
    [ "$aip_component" != cli ] || aip_key=journal
    aip_base="${manifest_dir}/components/${aip_key}/arches/${HOST_ARCH}/${PKG_VARIANT}"
    aip_name=$(cat "${aip_base}/package_identity/name")
    aip_version=$(cat "${aip_base}/package_identity/version")
    aip_arch=$(cat "${aip_base}/package_identity/arch")
    package_probe_identity "$aip_name"
    case "$PPROBE_STATE" in
        INSTALLED) ;;
        *)
            if [ "$PKG_VARIANT" = deb ]; then aip_audit="sudo dpkg --audit"; else aip_audit="sudo rpm -V $aip_name"; fi
            adopt_refuse package-unconfigured "$(solstone_msg 404 "$aip_name" "$aip_audit")"
            ;;
    esac
    [ "$PPROBE_ARCH" = "$aip_arch" ] \
        || adopt_refuse ownership-unknown "$(solstone_msg 402 "$aip_name" "$PPROBE_ARCH" "$aip_arch")"
    if [ "$PPROBE_VERSION" != "$aip_version" ]; then
        if package_candidate_is_older "$PPROBE_VERSION" "$aip_version"; then
            adopt_refuse downgrade-route-unsupported "$(solstone_msg 403 "$aip_name" "$PPROBE_VERSION")"
        fi
        ADOPT_PACKAGE_REPLACE="${ADOPT_PACKAGE_REPLACE}${ADOPT_PACKAGE_REPLACE:+ }${aip_component}"
        return 0
    fi
    aip_root=""
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then aip_root="$SOLSTONE_FAKE_ROOT"; fi
    aip_count=$(cat "${aip_base}/archive_inventory/_is_list" 2>/dev/null || true)
    case "$aip_count" in ''|*[!0123456789]*|0) adopt_refuse ownership-unknown "$(solstone_msg 423 "$aip_name")" ;; esac
    aip_sums="${SCRATCH_DIR}/adopt-${aip_component}.sha256"
    aip_listed="${SCRATCH_DIR}/adopt-${aip_component}.listed"
    aip_installed="${SCRATCH_DIR}/adopt-${aip_component}.installed"
    if ! awk -v base="${aip_base}/archive_inventory" -v count="$aip_count" -v root="$aip_root" \
        -v sums="$aip_sums" -v listed="$aip_listed" '
        function field(i, name,   f, v) {
            f = base "/" i "/" name
            v = ""
            if ((getline v < f) < 0) v = ""
            close(f)
            return v
        }
        BEGIN {
            for (i = 0; i < count; i++) {
                kind = field(i, "kind")
                path = field(i, "path")
                if (path == "" || path ~ /^\// || path ~ /(^|\/)\.\.?(\/|$)/ || index(path, "\t") || index(path, "\r")) exit 1
                if (kind == "dir") continue
                if (kind != "file") exit 1
                digest = field(i, "sha256")
                if (digest !~ /^[0-9a-f]+$/ || length(digest) != 64) exit 1
                printf "%s  %s/%s\n", digest, root, path > sums
                printf "/%s\n", path > listed
            }
        }'; then
        adopt_refuse ownership-unknown "$(solstone_msg 424 "$aip_name")"
    fi
    sort -u "$aip_listed" -o "$aip_listed"
    if ! package_file_list "$aip_name" > "${aip_installed}.raw"; then
        adopt_refuse query-failed "$(solstone_msg 80 "$aip_name")"
    fi
    : > "$aip_installed"
    : > "${aip_installed}.skipped"
    while IFS= read -r aip_path || [ -n "$aip_path" ]; do
        aip_left_out=0
        case "$aip_path" in
            '- /'*) aip_path=${aip_path#- }; aip_left_out=1 ;;
        esac
        case "$aip_path" in
            /.|'') continue ;;
            /*) ;;
            *) adopt_refuse ownership-unknown "$(solstone_msg 400 "$aip_name" "$aip_path")" ;;
        esac
        if [ -d "${aip_root}${aip_path}" ] && [ ! -L "${aip_root}${aip_path}" ]; then
            continue
        fi
        if [ ! -e "${aip_root}${aip_path}" ] && [ ! -L "${aip_root}${aip_path}" ]; then
            if [ "$aip_left_out" -eq 1 ] || { [ "$PKG_VARIANT" = deb ] && ! package_tools_faked && dpkg_path_excluded "$aip_path"; }; then
                printf '%s\n' "$aip_path" >> "${aip_installed}.skipped"
                continue
            fi
        fi
        printf '%s\n' "$aip_path" >> "$aip_installed"
    done < "${aip_installed}.raw"
    sort -u "$aip_installed" -o "$aip_installed"
    if [ -s "${aip_installed}.skipped" ]; then
        grep -Fvx -f "${aip_installed}.skipped" "$aip_listed" > "${aip_listed}.kept" || true
        mv -f "${aip_listed}.kept" "$aip_listed"
        awk -v root="$aip_root" 'NR == FNR { skip[root $0] = 1; next } { path = substr($0, 67); if (!(path in skip)) print }' \
            "${aip_installed}.skipped" "$aip_sums" > "${aip_sums}.kept"
        mv -f "${aip_sums}.kept" "$aip_sums"
    fi
    if ! cmp -s "$aip_listed" "$aip_installed"; then
        adopt_refuse digest-mismatch "$(solstone_msg 382 "$aip_name")"
    fi
    while IFS= read -r aip_path; do
        if [ -L "${aip_root}${aip_path}" ] || [ ! -f "${aip_root}${aip_path}" ]; then
            adopt_refuse digest-mismatch "$(solstone_msg 160 "$aip_path" "$aip_name")"
        fi
    done < "$aip_listed"
    if ! sha256sum -c --status "$aip_sums" 2>/dev/null; then
        aip_changed=$(sha256sum -c "$aip_sums" 2>/dev/null | awk '/: FAILED/ { sub(/: FAILED.*$/, ""); print; exit }')
        if [ -n "$aip_changed" ]; then
            adopt_refuse digest-mismatch "$(solstone_msg 155 "$aip_changed" "$aip_name")"
        fi
        adopt_refuse digest-mismatch "$(solstone_msg 401 "" "$aip_name")"
    fi
}

package_component_authority() {
    pca_component="$1"
    pca_mode="$2"
    PACKAGE_CLAIM=0
    PACKAGE_STATE_PRESENT=0
    pca_receipt=$(package_receipt_path)
    if { [ ! -e "$pca_receipt" ] && [ ! -L "$pca_receipt" ]; } \
        || package_receipt_records_nothing "$pca_receipt"; then
        pca_key="$pca_component"
        [ "$pca_component" = "cli" ] && pca_key="journal"
        pca_name=$(cat "${manifest_dir}/components/${pca_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
        if [ -n "$pca_name" ]; then
            package_probe_identity "$pca_name" discover
            [ "$PPROBE_STATE" = "ABSENT" ] || PACKAGE_STATE_PRESENT=1
        fi
        return 0
    fi
    if [ -L "$pca_receipt" ] || [ ! -f "$pca_receipt" ] || [ ! -r "$pca_receipt" ]; then
        report_exit "refusal" "receipt-read-failed" "$(solstone_msg 319)"
    fi
    if ! package_load_section "$pca_receipt" "$pca_component"; then
        pca_key="$pca_component"
        [ "$pca_component" = "cli" ] && pca_key="journal"
        pca_name=$(cat "${manifest_dir}/components/${pca_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
        if [ -n "$pca_name" ]; then
            package_probe_identity "$pca_name"
            if [ "$PPROBE_STATE" != "ABSENT" ]; then
                PACKAGE_STATE_PRESENT=1
                package_find_owner "$pca_receipt" "$pca_name" "$PPROBE_VERSION" "$PPROBE_ARCH"
                [ "$PFO_COUNT" -eq 0 ] || PACKAGE_CLAIM=1
            fi
        fi
        return 0
    fi
    PACKAGE_CLAIM=1
    [ "$PLS_ROUTE" = "$PKG_VARIANT" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 316 "$pca_component")"
    package_probe_identity "$PLS_NAME"
    if [ "$PPROBE_STATE" = "ABSENT" ]; then
        if [ "$pca_mode" != "removal" ] && [ "$PLS_PHASE" != "intended" ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 318 "$pca_component")"
        fi
        PACKAGE_STATE_PRESENT=0
        return 0
    fi
    PACKAGE_STATE_PRESENT=1
    if [ "$PPROBE_STATE" = UNCONFIGURED ] && [ "$PLS_PHASE" != intended ]; then
        report_exit refusal ownership-unknown "$(solstone_msg 465 "$PLS_NAME" "dpkg --audit")"
    fi
    pca_match=0
    if [ "$PPROBE_VERSION" = "$PLS_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_ARCH" ]; then pca_match=1; fi
    if [ "$PLS_HAS_PRIOR" -eq 1 ] && [ "$PPROBE_VERSION" = "$PLS_PRIOR_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_PRIOR_ARCH" ]; then pca_match=1; fi
    if [ "${PLS_HAS_ADOPT_PRIOR:-0}" -eq 1 ] && [ "$PPROBE_VERSION" = "$PLS_ADOPT_PRIOR_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_ADOPT_PRIOR_ARCH" ]; then pca_match=1; fi
    [ "$pca_match" -eq 1 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 303 "$pca_component")"
}

append_selected_component() {
    asc_var="$1"
    asc_component="$2"
    case "$asc_var" in
        TREE_SELECTED_COMPONENTS)
            case " $TREE_SELECTED_COMPONENTS " in *" $asc_component "*) return 0 ;; esac
            TREE_SELECTED_COMPONENTS="${TREE_SELECTED_COMPONENTS}${TREE_SELECTED_COMPONENTS:+ }${asc_component}"
            ;;
        PACKAGE_SELECTED_COMPONENTS)
            case " $PACKAGE_SELECTED_COMPONENTS " in *" $asc_component "*) return 0 ;; esac
            PACKAGE_SELECTED_COMPONENTS="${PACKAGE_SELECTED_COMPONENTS}${PACKAGE_SELECTED_COMPONENTS:+ }${asc_component}"
            ;;
    esac
}

resolve_component_route() {
    rcr_component="$1"
    rcr_require_existing="$2"
    rcr_mode="complete"
    [ "$OPT_UNINSTALL" -eq 0 ] || rcr_mode="removal"
    if [ "$rcr_component" = tmux ] && [ "${catalogue_has_tmux:-1}" -eq 0 ]; then rcr_mode="removal"; fi
    tree_component_authority "$rcr_component" "$rcr_mode"
    rcr_tree_claim="$TREE_CLAIM"
    rcr_tree_state="$TREE_STATE_PRESENT"
    package_component_authority "$rcr_component" "$rcr_mode"
    rcr_package_claim="$PACKAGE_CLAIM"
    rcr_package_state="$PACKAGE_STATE_PRESENT"
    if [ "$rcr_tree_claim" -eq 1 ] && [ "$rcr_package_claim" -eq 1 ]; then
        report_exit "refusal" "ownership-conflict" "$(solstone_msg 36 "$rcr_component")"
    fi
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ]; then
        case "$OPT_ROUTE" in
            tree)
                [ "$rcr_package_claim" -eq 0 ] || report_exit "refusal" "ownership-conflict" "$(solstone_msg 38 "$rcr_component")"
                if [ "$rcr_tree_claim" -eq 1 ]; then append_selected_component TREE_SELECTED_COMPONENTS "$rcr_component"; return 0; fi
                ;;
            package|deb|rpm)
                [ "$rcr_tree_claim" -eq 0 ] || report_exit "refusal" "ownership-conflict" "$(solstone_msg 39 "$rcr_component")"
                if [ "$rcr_package_claim" -eq 1 ]; then append_selected_component PACKAGE_SELECTED_COMPONENTS "$rcr_component"; return 0; fi
                ;;
        esac
    else
        if [ "$rcr_tree_claim" -eq 1 ]; then append_selected_component TREE_SELECTED_COMPONENTS "$rcr_component"; return 0; fi
        if [ "$rcr_package_claim" -eq 1 ]; then append_selected_component PACKAGE_SELECTED_COMPONENTS "$rcr_component"; return 0; fi
    fi
    if [ "$rcr_package_state" -eq 1 ] && [ "$rcr_mode" != removal ] \
        && ! { [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] && [ "$OPT_ROUTE" = tree ]; }; then
        rcr_adopt=0
        case "$rcr_component" in
            journal|cli) journal_tree_shape_present || rcr_adopt=1 ;;
            desktop) [ "$rcr_tree_state" -eq 1 ] || rcr_adopt=1 ;;
        esac
        rcr_key="$rcr_component"
        [ "$rcr_component" != cli ] || rcr_key=journal
        rcr_name=$(cat "${manifest_dir}/components/${rcr_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
        rcr_package_receipt=$(package_receipt_path)
        if [ -z "$rcr_name" ] || { [ -f "$rcr_package_receipt" ] && grep -Fqx "package_name=$rcr_name" "$rcr_package_receipt" 2>/dev/null; }; then
            rcr_adopt=0
        fi
        if [ "$rcr_adopt" -eq 1 ]; then
            authenticate_installed_package "$rcr_component"
            ADOPT_PACKAGE_COMPONENTS="${ADOPT_PACKAGE_COMPONENTS}${ADOPT_PACKAGE_COMPONENTS:+ }${rcr_component}"
            append_selected_component PACKAGE_SELECTED_COMPONENTS "$rcr_component"
            return 0
        fi
    fi
    if [ "$rcr_tree_state" -eq 1 ] || [ "$rcr_package_state" -eq 1 ]; then
        case "$rcr_component" in
            journal|cli)
                rcr_unrecorded="$(solstone_msg 486)"
                if [ "$rcr_package_state" -eq 1 ]; then
                    if [ "$rcr_mode" = removal ]; then
                        report_exit refusal ownership-unknown "$(solstone_msg 12 ".deb" ".rpm" "$rcr_unrecorded" "--route package")"
                    fi
                    report_exit refusal ownership-unknown "$(solstone_msg 13 ".deb" ".rpm" "$rcr_unrecorded" "--route package")"
                fi
                if journal_tree_shape_present; then
                    [ "$rcr_mode" != removal ] \
                        || report_exit refusal ownership-unknown "$(solstone_msg 14 "$OPT_PREFIX" "$rcr_unrecorded")"
                    report_exit refusal ownership-unknown "$(solstone_msg 15 "$OPT_PREFIX" "$rcr_unrecorded" "$(native_recovery "$rcr_component")")"
                fi
                report_exit refusal ownership-unknown "$(solstone_msg 11 "$rcr_unrecorded" "https://github.com/solpbc/solstone-journal/blob/main/INSTALL.md")"
                ;;
        esac
        report_exit refusal ownership-unknown "$(solstone_msg 189 "$rcr_component")"
    fi
    if [ "$rcr_require_existing" -eq 1 ]; then
        return 1
    fi
    case "$OPT_ROUTE" in
        package|deb|rpm) append_selected_component PACKAGE_SELECTED_COMPONENTS "$rcr_component" ;;
        *) append_selected_component TREE_SELECTED_COMPONENTS "$rcr_component" ;;
    esac
    return 0
}

receipt_section_count() {
    rsc_file="$1"
    rsc_section="$2"
    awk -v wanted="[$rsc_section]" '$0 == wanted { count++ } END { print count + 0 }' "$rsc_file"
}

discover_upgrade_selection() {
    dus_tree=$(tree_receipt_path)
    dus_package=$(package_receipt_path)
    SELECTED_COMPONENTS=""
    for dus_file in "$dus_tree" "$dus_package"; do
        if [ -e "$dus_file" ] || [ -L "$dus_file" ]; then
            if [ -L "$dus_file" ] || [ ! -f "$dus_file" ] || [ ! -r "$dus_file" ]; then
                report_exit "refusal" "receipt-read-failed" "$(solstone_msg 175)"
            fi

            for dus_component in journal cli desktop tmux; do
                dus_count=$(receipt_section_count "$dus_file" "component:${dus_component}")
                case "$dus_count" in
                    0) continue ;;
                    1) ;;
                    *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 174 "$dus_component")" ;;
                esac
                dus_role=$(receipt_value "$dus_file" "component:${dus_component}" role 2>/dev/null) \
                    || report_exit "refusal" "ownership-unknown" "$(solstone_msg 173 "$dus_component")"
                [ "$dus_role" = "$dus_component" ] \
                    || report_exit "refusal" "ownership-unknown" "$(solstone_msg 172 "$dus_component")"
                case " $SELECTED_COMPONENTS " in
                    *" $dus_component "*) ;;
                    *) SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }${dus_component}" ;;
                esac
            done
        fi
    done
    for dus_component in journal desktop; do
        case "$dus_component: $SELECTED_COMPONENTS " in
            journal:*" journal "*|journal:*" cli "*|desktop:*" desktop "*) continue ;;
        esac
        dus_name=$(cat "${manifest_dir}/components/${dus_component}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
        [ -n "$dus_name" ] || continue
        package_probe_identity "$dus_name" discover
        [ "$PPROBE_STATE" != ABSENT ] || continue
        [ "$dus_component" != journal ] || ! standalone_receipt_present || continue
        SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }${dus_component}"
    done
    case " $SELECTED_COMPONENTS " in
        *" journal "*|*" cli "*) ;;
        *)
            if standalone_receipt_present; then
                dus_role=$(plain_receipt_value "${STANDALONE_PREFIX}/install-receipt" role 2>/dev/null || true)
                case "$dus_role" in cli) ;; *) dus_role=journal ;; esac
                SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }${dus_role}"
            fi
            ;;
    esac
    if [ -z "$SELECTED_COMPONENTS" ]; then
        for dus_component in journal desktop tmux; do
            if tree_state_present "$dus_component"; then
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 179)"
            fi
            dus_name=$(cat "${manifest_dir}/components/${dus_component}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
            if [ -n "$dus_name" ]; then
                package_probe_identity "$dus_name"
                [ "$PPROBE_STATE" = "ABSENT" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 185 "$dus_name")"
            fi
        done
        report_exit "refusal" "no-selection" "$(solstone_msg 287)"
    fi
    case " $SELECTED_COMPONENTS " in
        *" journal "*) case " $SELECTED_COMPONENTS " in *" cli "*) report_exit "refusal" "source-ambiguous" "$(solstone_msg 32)" ;; esac ;;
    esac
}

print_help() {
    if [ -t 1 ]; then
        _sol_help=$SOLSTONE_HUMAN_LANG
    else
        _sol_help=en-US
    fi
    case "$_sol_help" in
        es-419)
            cat <<'SOLSTONE_HELP_es_419'
instalador de solstone para Linux y macOS

uso: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (la app de solstone, incluye la terminal)
                       macOS: journal, app
                       all selecciona el conjunto de apps compatible con esta computadora
  --all                seleccionar todos los componentes disponibles
  --upgrade            actualizar solo los componentes que ya administra este instalador
  --uninstall          quitar el software seleccionado que administra este instalador y conservar tu diario y tus datos
  --dry-run            verificar y previsualizar sin cambiar la instalación
  --list               listar el catálogo de versiones firmado
  --prefix DIR         ruta absoluta del directorio de instalación (por defecto: $HOME/.local)
  --route ROUTE        tree (por defecto), package, deb o rpm. se conserva el método de instalación existente
  --lane LANE          release (por defecto), staging o dev
  --version VERSION    seleccionar release de plataforma (predeterminado: latest en el canal)
  --origin URL         origen de descarga (por defecto: https://updates.solstone.app)
  --no-start           dejar la configuración y el inicio del servicio a tu cargo
  --no-path            dejar a tu cargo la configuración de PATH en la shell
  --no-auto-update     linux: dejar desactivadas las actualizaciones diarias para una app o un diario nuevos en tu carpeta personal
  --non-interactive    omite el menú de componentes y exige que indiques qué componentes instalar
  --confirm-package-command
                       mostrar cada comando de instalación de paquete de linux y esperar la aprobación
  --yes, -y            se admite en ejecuciones sin supervisión
  --json               un resultado JSON en stdout; diagnósticos en stderr
  --help, -h           mostrar esta ayuda; con --json, devolverla como JSON

Linux requiere curl o wget, awk, tar, sha256sum y flock.
El instalador usa minisign de PATH o descarga una copia de una versión fijada.
Para instalar en macOS, necesitas Apple Silicon y macOS 15 o posterior. El instalador coloca, ya firmados,
paquetes de app notarizados en /Applications. las actualizaciones de cada app se hacen dentro de la propia app.

ejemplos (después de guardar https://solstone.app/install.sh como install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

si no eliges ningún componente, una terminal interactiva muestra el menú de componentes.
en linux sin una terminal, elige los componentes con --components.
SOLSTONE_HELP_es_419
            return
            ;;
        de)
            cat <<'SOLSTONE_HELP_de'
solstone-Installationsprogramm für Linux und macOS

Verwendung: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (die solstone-App, enthält Terminal)
                       macOS: journal, app
                       all wählt die Apps aus, die auf diesem Computer unterstützt werden
  --all                alle verfügbaren Komponenten auswählen
  --upgrade            nur Komponenten aktualisieren, die dieses Installationsprogramm bereits verwaltet
  --uninstall          ausgewählte zugehörige Software entfernen; dein Journal und deine Daten behalten
  --dry-run            überprüfen und eine Vorschau anzeigen, ohne die Installation zu ändern
  --list               den signierten Release-Katalog auflisten
  --prefix DIR         absoluter Pfad zum Installationsverzeichnis (Standard: $HOME/.local)
  --route ROUTE        tree (Standard), package, deb oder rpm; die bisherige Installationsart bleibt erhalten
  --lane LANE          release (Standard), staging oder dev
  --version VERSION    ein release der Plattform auswählen (Standard im Kanal: latest)
  --origin URL         Download-Ursprung (Standard: https://updates.solstone.app)
  --no-start           Einrichtung und Start des Dienstes dir überlassen
  --no-path            Shell-PATH-Konfiguration dir überlassen
  --no-auto-update     Linux: tägliche Aktualisierungen für eine neue App oder ein neues Journal in deinem Home-Verzeichnis ausgeschaltet lassen
  --non-interactive    das Komponentenmenü nie öffnen; Komponenten ausdrücklich auswählen
  --confirm-package-command
                       jeden Befehl zur Linux-Paketinstallation anzeigen und auf Bestätigung warten
  --yes, -y            für unbeaufsichtigte Aufrufe akzeptiert
  --json               ein JSON-Ergebnis auf stdout, Diagnosemeldungen auf stderr
  --help, -h           diese Hilfe anzeigen; mit --json sie als JSON zurückgeben

Linux erfordert curl oder wget, awk, tar, sha256sum und flock.
Das Installationsprogramm verwendet minisign aus PATH oder lädt eine Kopie in einer fest vorgegebenen Version herunter.
macOS erfordert Apple Silicon und macOS 15 oder neuer. Das Programm installiert signierte und
notarisierte App-Bundles in /Applications; App-Aktualisierungen bleiben in jeder App.

Beispiele (nach dem Speichern von https://solstone.app/install.sh als install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

ohne eine Auswahl zeigt ein interaktives Terminal das Komponentenmenü.
wähle unter Linux ohne Terminal die Komponenten mit --components.
SOLSTONE_HELP_de
            return
            ;;
        it)
            cat <<'SOLSTONE_HELP_it'
programma di installazione di solstone per Linux e macOS

uso: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (l'app di solstone, include il terminale)
                       macOS: journal, app
                       all seleziona l'insieme di app supportato per questo computer
  --all                seleziona tutti i componenti disponibili
  --upgrade            aggiorna solo i componenti già gestiti da questo programma di installazione
  --uninstall          rimuovi il software selezionato gestito dal programma di installazione. il tuo diario e i tuoi dati restano al loro posto
  --dry-run            verifica e mostra l'anteprima senza modificare l'installazione
  --list               mostra il catalogo firmato delle release
  --prefix DIR         percorso assoluto della directory di installazione (predefinito: $HOME/.local)
  --route ROUTE        tree (predefinito), package, deb o rpm. mantiene il metodo di gestione dell'installazione esistente
  --lane LANE          release (predefinito), staging, o dev
  --version VERSION    seleziona una release della piattaforma (predefinita nel canale: latest)
  --origin URL         origine dei download (predefinita: https://updates.solstone.app)
  --no-start           lascia a te la configurazione e l'avvio del servizio
  --no-path            lascia a te la configurazione PATH della shell
  --no-auto-update     linux: lascia disattivati gli aggiornamenti giornalieri per una nuova app o un nuovo diario nella tua cartella home
  --non-interactive    non aprire mai il menu dei componenti; seleziona i componenti in modo esplicito
  --confirm-package-command
                       mostra ogni comando di installazione dei pacchetti linux e attendi l'approvazione
  --yes, -y            si può usare per le esecuzioni non presidiate
  --json               un risultato JSON su stdout; diagnostica su stderr
  --help, -h           mostra questo aiuto; con --json, restituiscilo come JSON

Linux richiede curl o wget, awk, tar, sha256sum e flock.
Il programma di installazione usa minisign da PATH o scarica una copia di una versione prefissata.
macOS richiede Apple Silicon e macOS 15 o successivo. Il programma installa, già firmati,
bundle di app notarizzati in /Applications. gli aggiornamenti si fanno all'interno di ogni app.

esempi (dopo aver salvato https://solstone.app/install.sh come install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

se non scegli alcun componente, il menu dei componenti compare nel terminale interattivo.
su linux senza un terminale, scegli i componenti con --components.
SOLSTONE_HELP_it
            return
            ;;
        te)
            cat <<'SOLSTONE_HELP_te'
Linux మరియు macOS కోసం solstone ఇన్‌స్టాలర్

usage: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (టర్మినల్‌తో సహా solstone యాప్)
                       macOS: journal, app
                       ఈ కంప్యూటర్‌లో మద్దతు ఉన్న యాప్‌లను all ఎంచుకుంటుంది
  --all                అందుబాటులో ఉన్న కాంపోనెంట్‌లన్నీ ఎంచుకోండి
  --upgrade            ఈ ఇన్‌స్టాలర్ ఇప్పటికే నిర్వహించే కాంపోనెంట్‌లను మాత్రమే అప్‌డేట్ చేయండి
  --uninstall          ఇన్‌స్టాలర్ నిర్వహించే సాఫ్ట్‌వేర్‌లో మీరు ఎంచుకున్నదాన్ని తీసివేయండి. మీ జర్నల్, డేటా అలాగే ఉంటాయి
  --dry-run            ఇన్‌స్టాల్‌ను మార్చకుండా ధృవీకరించి ప్రివ్యూ చూడండి
  --list               సంతకం చేసిన రిలీజ్ కేటలాగ్‌ను చూపించండి
  --prefix DIR         ఇన్‌స్టాల్ డైరెక్టరీ పూర్తి పాత్ (డిఫాల్ట్: $HOME/.local)
  --route ROUTE        tree (డిఫాల్ట్), package, deb, లేదా rpm; ఉన్న యాజమాన్యం ఉంచుకోండి
  --lane LANE          release (డిఫాల్ట్), staging, లేదా dev
  --version VERSION    ప్లాట్‌ఫామ్ releaseను ఎంచుకోండి (ఛానెల్‌లో డిఫాల్ట్: latest)
  --origin URL         డౌన్‌లోడ్ ఆరిజిన్ (డిఫాల్ట్: https://updates.solstone.app)
  --no-start           సేవ సెటప్, స్టార్ట్ మీరే చేసుకోండి
  --no-path            షెల్‌లో PATH కాన్ఫిగరేషన్ మీరే చేసుకోండి
  --no-auto-update     linux: మీ హోమ్ ఫోల్డర్‌లోని కొత్త యాప్ లేదా జర్నల్ కోసం రోజువారీ అప్‌డేట్‌లను ఆఫ్‌లో ఉంచండి
  --non-interactive    కాంపోనెంట్ మెనూ తెరవదు. ఏ కాంపోనెంట్‌లు కావాలో స్పష్టంగా ఎంచుకోండి
  --confirm-package-command
                       ప్రతి linux ప్యాకేజీ ఇన్‌స్టాల్ కమాండ్ చూపించి ఆమోదం కోసం వేచి ఉండండి
  --yes, -y            పర్యవేక్షణ లేకుండా నడిపేటప్పుడు వాడవచ్చు
  --json               stdout మీద ఒక JSON ఫలితం; stderr మీద డయాగ్నస్టిక్స్
  --help, -h           ఈ సహాయం చూపండి; --json తో, దాన్ని JSON గా ఇవ్వండి

Linux కు curl లేదా wget, awk, tar, sha256sum, మరియు flock అవసరం.
ఇన్‌స్టాలర్ PATH నుండి minisign వాడుతుంది, లేదా పిన్ చేసిన కాపీని డౌన్‌లోడ్ చేస్తుంది.
macOSలో ఇన్‌స్టాల్ చేయడానికి Apple Silicon, macOS 15 లేదా ఆ తర్వాతి వెర్షన్ అవసరం. ఇన్‌స్టాలర్ సంతకం ఉన్న, నోటరైజ్ అయిన యాప్ బండిల్‌లను కింద చూపిన డైరెక్టరీలో ఇన్‌స్టాల్ చేస్తుంది.
నోటరైజ్ చేసిన యాప్ బండిల్‌లు /Applicationsలో ఉంటాయి. ప్రతి యాప్‌కి దానిలోనే అప్‌డేట్‌లు జరుగుతాయి.

ఉదాహరణలు (https://solstone.app/install.sh ను install.sh గా సేవ్ చేసిన తర్వాత):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

కాంపోనెంట్‌లు ఎంచుకోకపోతే ఇంటరాక్టివ్ టర్మినల్‌లో కాంపోనెంట్ మెనూ కనిపిస్తుంది.
టర్మినల్ లేని linux లో, --components తో కాంపోనెంట్‌లను ఎంచుకోండి.
SOLSTONE_HELP_te
            return
            ;;
        th)
            cat <<'SOLSTONE_HELP_th'
ตัวติดตั้ง solstone สำหรับ Linux และ macOS

วิธีใช้: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (แอป solstone รวมเทอร์มินัล)
                       macOS: journal, app
                       all จะเลือกชุดแอปที่รองรับเครื่องนี้
  --all                เลือกส่วนประกอบที่มีทั้งหมด
  --upgrade            อัปเดตเฉพาะส่วนประกอบที่ตัวติดตั้งนี้เป็นเจ้าของอยู่แล้ว
  --uninstall          นำซอฟต์แวร์ที่เลือกและอยู่ในการจัดการออก โดยเก็บ journal และข้อมูลของคุณไว้
  --dry-run            ยืนยันและดูตัวอย่างโดยไม่เปลี่ยนการติดตั้ง
  --list               แสดงรายการในแค็ตตาล็อกรุ่นที่ลงลายเซ็นแล้ว
  --prefix DIR         ไดเรกทอรีติดตั้งแบบสัมบูรณ์ (ค่าเริ่มต้น: $HOME/.local)
  --route ROUTE        tree (ค่าเริ่มต้น), package, deb หรือ rpm โดยคงความเป็นเจ้าของเดิมไว้
  --lane LANE          release (ค่าเริ่มต้น), staging หรือ dev
  --version VERSION    เลือก release ของแพลตฟอร์ม (ค่าเริ่มต้น: latest ในช่องทางที่เลือก)
  --origin URL         ต้นทางดาวน์โหลด (ค่าเริ่มต้น: https://updates.solstone.app)
  --no-start           ให้คุณตั้งค่าและเริ่มบริการเอง
  --no-path            ให้คุณกำหนดค่า PATH ของเชลล์เอง
  --no-auto-update     linux: ปิดการอัปเดตรายวันไว้สำหรับแอปหรือ journal ใหม่ในโฟลเดอร์หลักของคุณ
  --non-interactive    ข้ามเมนูส่วนประกอบเสมอ ให้ระบุส่วนประกอบที่เลือกโดยตรง
  --confirm-package-command
                       แสดงคำสั่งติดตั้งแพ็กเกจ linux ทีละคำสั่งแล้วรออนุมัติ
  --yes, -y            ใช้ได้เมื่อรันโดยไม่ต้องรอการตอบกลับ
  --json               ผลลัพธ์ JSON หนึ่งรายการทาง stdout และข้อความวินิจฉัยทาง stderr
  --help, -h           แสดงวิธีใช้นี้ ระบุ --json เพื่อส่งกลับเป็น JSON

Linux ต้องใช้ curl หรือ wget ร่วมกับ awk, tar, sha256sum และ flock
ตัวติดตั้งใช้ minisign จาก PATH หรือดาวน์โหลดสำเนาที่ตรึงเวอร์ชันไว้
macOS ต้องใช้ Apple Silicon และ macOS 15 ขึ้นไป ตัวติดตั้งจะติดตั้งชุดไฟล์แอปที่ลงลายเซ็น
และผ่านการรับรองใน /Applications การอัปเดตยังทำภายในแต่ละแอป

ตัวอย่าง (หลังบันทึก https://solstone.app/install.sh เป็น install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

ถ้ายังไม่ได้เลือกส่วนประกอบ เทอร์มินัลแบบโต้ตอบจะแสดงเมนูส่วนประกอบ
บน linux ที่ไม่มีเทอร์มินัล ให้เลือกส่วนประกอบด้วย --components
SOLSTONE_HELP_th
            return
            ;;
        hi)
            cat <<'SOLSTONE_HELP_hi'
Linux और macOS के लिए solstone इंस्टॉलर

इस्तेमाल: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (solstone ऐप, टर्मिनल शामिल है)
                       macOS: journal, app
                       all इस कंप्यूटर के लिए समर्थित ऐप चुनता है
  --all                सभी उपलब्ध घटक चुनें
  --upgrade            सिर्फ़ वही घटक अपडेट करें जिनका प्रबंधन इस इंस्टॉलर के पास पहले से है
  --uninstall          चुने गए प्रबंधित सॉफ़्टवेयर हटाएँ। अपना जर्नल और डेटा रखें।
  --dry-run            इंस्टॉलेशन बदले बिना सत्यापित करें और प्रीव्यू देखें
  --list               हस्ताक्षरित रिलीज़ कैटलॉग की सूची दिखाएँ
  --prefix DIR         इंस्टॉलेशन डायरेक्टरी का पूरा पाथ (डिफ़ॉल्ट: $HOME/.local)
  --route ROUTE        tree (डिफ़ॉल्ट), package, deb या rpm। मौजूदा प्रबंधन बनाए रखें।
  --lane LANE          release (डिफ़ॉल्ट), staging या dev
  --version VERSION    प्लेटफ़ॉर्म release चुनें (इस चैनल में डिफ़ॉल्ट: latest)
  --origin URL         डाउनलोड ऑरिजिन (डिफ़ॉल्ट: https://updates.solstone.app)
  --no-start           सेवा का सेटअप और उसे शुरू करने का काम आप पर छोड़ें
  --no-path            शेल PATH कॉन्फ़िगर करने का काम आप पर छोड़ें
  --no-auto-update     Linux: अपने होम फ़ोल्डर में नए ऐप या जर्नल के लिए रोज़ाना के अपडेट बंद रखें
  --non-interactive    घटकों का मेनू कभी न खोलें। सीधे घटक चुनें।
  --confirm-package-command
                       हर Linux पैकेज का इंस्टॉलेशन कमांड दिखाएँ और मंज़ूरी मिलने तक रुकें
  --yes, -y            बिना देखरेख के चलाने पर मान्य
  --json               stdout पर एक JSON नतीजा। निदान की जानकारी stderr पर।
  --help, -h           यह मदद दिखाएँ। --json के साथ इसे JSON में दें।

Linux के लिए curl या wget, और साथ में awk, tar, sha256sum और flock चाहिए।
इंस्टॉलर PATH से minisign इस्तेमाल करता है या उसकी पिन की हुई कॉपी डाउनलोड करता है।
macOS के लिए Apple Silicon और macOS 15 या नया वर्शन चाहिए। यह हस्ताक्षरित,
Apple से नोटराइज़ किए गए ऐप बंडल /Applications में इंस्टॉल करता है। हर ऐप के अपडेट उसी में होते हैं।

उदाहरण (https://solstone.app/install.sh को install.sh के नाम से सहेजने के बाद):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

कुछ न चुनने पर इंटरैक्टिव टर्मिनल घटकों का मेनू दिखाता है।
Linux पर टर्मिनल के बिना --components से घटक चुनें।
SOLSTONE_HELP_hi
            return
            ;;
        my)
            cat <<'SOLSTONE_HELP_my'
Linux နှင့် macOS အတွက် solstone ထည့်သွင်းရေးပရိုဂရမ်

usage: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (တာမီနယ် ပါဝင်သည့် solstone အက်ပ်)
                       macOS: journal, app
                       all သည် ဤကွန်ပျူတာအတွက် ပံ့ပိုးထားသော အက်ပ်များကို ရွေးပေးသည်။
  --all                ရနိုင်သည့် အစိတ်အပိုင်းအားလုံးကို ရွေးပါ။
  --upgrade            ဤထည့်သွင်းရေးပရိုဂရမ်က ပိုင်ဆိုင်ထားပြီးသား အစိတ်အပိုင်းများကိုသာ အပ်ဒိတ်လုပ်ပါ။
  --uninstall          ပိုင်ဆိုင်ပြီး ရွေးထားသည့် ဆော့ဖ်ဝဲကို ဖယ်ရှားသည်။ ဂျာနယ်နှင့် ဒေတာကို ဆက်သိမ်းထားသည်။
  --dry-run            ထည့်သွင်းမှုကို မပြောင်းဘဲ စစ်ဆေးအတည်ပြုပြီး ကြိုကြည့်ပါ။
  --list               လက်မှတ်ထိုးထားသည့် ဖြန့်ချိမှု စာရင်းကို စာရင်းပြပါ။
  --prefix DIR         ထည့်သွင်းမည့် ဖိုင်လမ်းညွှန်၏ လမ်းကြောင်းအပြည့်အစုံ (မူလတန်ဖိုး — $HOME/.local)
  --route ROUTE        tree (မူလတန်ဖိုး)၊ package၊ deb သို့မဟုတ် rpm။ ရှိပြီးသား ပိုင်ဆိုင်မှုကို ဆက်ထားသည်။
  --lane LANE          release (မူလတန်ဖိုး)၊ staging သို့မဟုတ် dev
  --version VERSION    ပလက်ဖောင်း release ကို ရွေးပါ (ထိုဖြန့်ချိမှု လမ်းကြောင်း၏ မူလတန်ဖိုး — latest)
  --origin URL         ဒေါင်းလုဒ် ရင်းမြစ် (မူလတန်ဖိုး — https://updates.solstone.app)
  --no-start           ဝန်ဆောင်မှု စီစဉ်သတ်မှတ်ခြင်းနှင့် စတင်ခြင်းကို ကိုယ်တိုင်လုပ်ရန် ချန်ထားသည်။
  --no-path            shell PATH ကို ကိုယ်တိုင် စီစဉ်သတ်မှတ်ရန် ချန်ထားသည်။
  --no-auto-update     linux: သင့်ပင်မဖိုင်တွဲရှိ အက်ပ်အသစ် သို့မဟုတ် ဂျာနယ်အသစ်အတွက် နေ့စဉ် အပ်ဒိတ်များကို ပိတ်ထား
  --non-interactive    အစိတ်အပိုင်း မီနူးကို မဖွင့်ပါ။ အစိတ်အပိုင်းများကို အတိအကျ ရွေးပါ။
  --confirm-package-command
                       linux ပက်ကေ့ချ် ထည့်သွင်းသည့် ကွန်မန်း တစ်ခုချင်းစီကို ပြပြီး အတည်ပြုချက်ကို စောင့်ပါ။
  --yes, -y            ကြည့်ရှုထိန်းချုပ်သူမရှိဘဲ အသုံးပြုရာတွင် လက်ခံသည်
  --json               stdout တွင် JSON ရလဒ်တစ်ခု၊ stderr တွင် ပြဿနာ စစ်ဆေးချက်များ
  --help, -h           ဤအကူအညီကို ပြပါ။ --json ပါလျှင် JSON အဖြစ် ပြန်ပေးပါ။

Linux အတွက် curl သို့မဟုတ် wget တစ်ခုခုနှင့် awk၊ tar၊ sha256sum၊ flock လိုသည်။
ထည့်သွင်းရေးပရိုဂရမ်က PATH မှ minisign ကို သုံးသည် သို့မဟုတ် သတ်မှတ်ထားသည့် မိတ္တူကို ဒေါင်းလုဒ်လုပ်သည်။
macOS အတွက် Apple Silicon နှင့် macOS 15 သို့မဟုတ် နောက်ပိုင်းဗားရှင်း လိုသည်။ ထည့်သွင်းမည့်အရာမှာ လက်မှတ်ထိုးထားပြီး
/Applications ရှိ notarization အတည်ပြုထားသည့် အက်ပ်စုစည်းဖိုင်များ ဖြစ်သည်။ အပ်ဒိတ်များကို အက်ပ်တစ်ခုချင်း၏ အတွင်း၌သာ လုပ်ဆောင်သည်။

ဥပမာများ (https://solstone.app/install.sh ကို install.sh အဖြစ် သိမ်းပြီးနောက်) —
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

ဘာမျှ မရွေးလျှင် တုံ့ပြန်နိုင်သည့် တာမီနယ်က အစိတ်အပိုင်း မီနူးကို ပြသည်။
တာမီနယ်မရှိသည့် linux တွင် အစိတ်အပိုင်းများကို --components ဖြင့် ရွေးပါ။
SOLSTONE_HELP_my
            return
            ;;
        zh-Hans)
            cat <<'SOLSTONE_HELP_zh_Hans'
适用于 Linux 和 macOS 的 solstone 安装程序

usage: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop（solstone 应用，含终端）
                       macOS: journal, app
                       all 会为这台电脑选择受支持的应用组合
  --all                选择全部可用组件
  --upgrade            只更新已经由此安装程序拥有的组件
  --uninstall          移除所选的已归属软件；保留你的 journal 和数据
  --dry-run            校验并预览，且不更改安装
  --list               列出已签名的发布目录
  --prefix DIR         安装目录的绝对路径（默认：$HOME/.local）
  --route ROUTE        tree（默认）、package、deb 或 rpm；保留现有归属
  --lane LANE          release（默认）、staging 或 dev
  --version VERSION    选择平台 release（默认：通道中的 latest）
  --origin URL         下载来源（默认：https://updates.solstone.app）
  --no-start           由你设置并启动服务
  --no-path            由你配置 shell 的 PATH
  --no-auto-update     linux：主文件夹中的新应用或 journal 保持每日更新关闭
  --non-interactive    从不打开组件菜单；显式选择组件
  --confirm-package-command
                       显示每条 linux 软件包安装命令，并等待批准
  --yes, -y            无人值守调用时可以接受
  --json               在 stdout 上输出一条 JSON 结果；诊断信息在 stderr 上
  --help, -h           显示此帮助；加上 --json 时，以 JSON 返回

Linux 需要 curl 或 wget、awk、tar、sha256sum 和 flock。
安装程序使用来自 PATH 的 minisign，或下载一份已固定的副本。
macOS 需要 Apple Silicon 和 macOS 15 或更高版本。安装程序会把已签名且
经过公证的应用包安装到 /Applications；各应用仍在应用内更新。

示例（把 https://solstone.app/install.sh 另存为 install.sh 之后）：
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

如果未做选择，交互式终端会显示组件菜单。
在没有终端的 linux 上，用 --components 选择组件。
SOLSTONE_HELP_zh_Hans
            return
            ;;
        fr)
            cat <<'SOLSTONE_HELP_fr'
installateur solstone pour Linux et macOS

usage: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (l’app solstone, terminal inclus)
                       macOS: journal, app
                       all sélectionne les apps prises en charge sur cet ordinateur
  --all                sélectionner tous les composants disponibles
  --upgrade            mettre à jour uniquement les composants déjà gérés par cet installateur
  --uninstall          supprimer les logiciels sélectionnés que l’installation gère. conserver ton journal et tes données
  --dry-run            vérifier et afficher un aperçu sans modifier l’installation
  --list               afficher le catalogue signé des versions
  --prefix DIR         répertoire d’installation absolu (par défaut : $HOME/.local)
  --route ROUTE        tree (par défaut), package, deb ou rpm ; conserve le mode de gestion actuel
  --lane LANE          release (par défaut), staging ou dev
  --version VERSION    sélectionner une release de la plateforme (par défaut dans ce canal : latest)
  --origin URL         origine du téléchargement (par défaut : https://updates.solstone.app)
  --no-start           te laisser configurer et démarrer le service
  --no-path            te laisser configurer PATH pour le shell
  --no-auto-update     linux : laisser les mises à jour quotidiennes désactivées pour une nouvelle app ou un nouveau journal dans ton répertoire personnel
  --non-interactive    ne jamais ouvrir le menu des composants. sélectionner explicitement les composants
  --confirm-package-command
                       afficher chaque commande d’installation de paquet linux et attendre ton accord
  --yes, -y            accepté pour les appels sans intervention
  --json               un résultat JSON sur stdout. les diagnostics vont sur stderr
  --help, -h           afficher cette aide. avec --json, la renvoyer au format JSON

Linux requiert curl ou wget, ainsi que awk, tar, sha256sum et flock.
L’installateur utilise minisign depuis PATH ou télécharge la copie de référence.
macOS nécessite Apple Silicon et macOS 15 ou une version ultérieure. Il installe des paquets d’app signés et
bundles d’apps notariés dans /Applications. les mises à jour restent dans chaque app.

exemples (après avoir enregistré https://solstone.app/install.sh sous install.sh) :
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

sans sélection, un terminal interactif affiche le menu des composants.
sur linux sans terminal, choisis les composants avec --components.
SOLSTONE_HELP_fr
            return
            ;;
        pt-BR)
            cat <<'SOLSTONE_HELP_pt_BR'
instalador do solstone para Linux e macOS

uso: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (o app solstone, inclui o terminal)
                       macOS: journal, app
                       all seleciona o conjunto de apps compatível com este computador
  --all                seleciona todos os componentes disponíveis
  --upgrade            atualiza só os componentes que já estão sob a posse deste instalador
  --uninstall          remove o software selecionado que está sob a posse do instalador; mantém o seu diário e os seus dados
  --dry-run            verifica e mostra a prévia sem alterar a instalação
  --list               lista o catálogo assinado do lançamento
  --prefix DIR         diretório absoluto de instalação (padrão: $HOME/.local)
  --route ROUTE        tree (padrão), package, deb ou rpm; mantém a posse existente
  --lane LANE          release (padrão), staging ou dev
  --version VERSION    seleciona uma release da plataforma (padrão: latest na faixa)
  --origin URL         origem do download (padrão: https://updates.solstone.app)
  --no-start           deixa a configuração e o início do serviço com você
  --no-path            deixa a configuração de shell PATH com você
  --no-auto-update     linux: deixar as atualizações diárias desativadas para um novo app ou diário na sua pasta pessoal
  --non-interactive    nunca abre o menu de componentes; selecione os componentes explicitamente
  --confirm-package-command
                       mostra cada comando de instalação de pacote do linux e espera aprovação
  --yes, -y            aceito em invocações sem interação
  --json               um resultado JSON em stdout; diagnósticos em stderr
  --help, -h           mostra esta ajuda; com --json, devolve a ajuda como JSON

O Linux exige curl ou wget, awk, tar, sha256sum e flock.
O instalador usa o minisign do PATH ou baixa uma cópia fixada.
O macOS exige Apple Silicon e o macOS 15 ou posterior. Ele instala pacotes
de app assinados e notarizados em /Applications; as atualizações do app continuam dentro de cada app.

exemplos (depois de salvar https://solstone.app/install.sh como install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

sem uma seleção, um terminal interativo mostra o menu de componentes.
no linux sem um terminal, escolha os componentes com --components.
SOLSTONE_HELP_pt_BR
            return
            ;;
        id)
            cat <<'SOLSTONE_HELP_id'
penginstal solstone untuk Linux dan macOS

penggunaan: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (aplikasi solstone, mencakup terminal)
                       macOS: journal, app
                       all memilih kumpulan aplikasi yang didukung untuk komputer ini
  --all                pilih semua komponen yang tersedia
  --upgrade            perbarui hanya komponen yang sudah dimiliki penginstal ini
  --uninstall          copot perangkat lunak milik penginstal yang dipilih; pertahankan jurnal dan data Anda
  --dry-run            verifikasi dan pratinjau tanpa mengubah instalasi
  --list               tampilkan daftar katalog rilis yang ditandatangani
  --prefix DIR         direktori instalasi absolut (default: $HOME/.local)
  --route ROUTE        tree (default), package, deb, atau rpm; pertahankan kepemilikan yang ada
  --lane LANE          release (default), staging, atau dev
  --version VERSION    pilih versi release platform (default: latest di kanal rilis tersebut)
  --origin URL         sumber unduhan (default: https://updates.solstone.app)
  --no-start           biarkan Anda menyiapkan/memulai layanan sendiri
  --no-path            biarkan Anda mengonfigurasi PATH shell sendiri
  --no-auto-update     linux: biarkan pembaruan harian nonaktif untuk aplikasi atau jurnal baru di folder home Anda
  --non-interactive    jangan pernah buka menu komponen; pilih komponen secara eksplisit
  --confirm-package-command
                       tampilkan setiap perintah instalasi paket linux dan tunggu persetujuan
  --yes, -y            diterima untuk pemanggilan tanpa interaksi
  --json               satu hasil JSON di stdout; diagnostik di stderr
  --help, -h           tampilkan bantuan ini; dengan --json, kembalikan sebagai JSON

Linux memerlukan curl atau wget, awk, tar, sha256sum, dan flock.
Penginstal menggunakan minisign dari PATH atau mengunduh salinan yang di-pin.
macOS memerlukan Apple Silicon dan macOS 15 atau yang lebih baru. Penginstal ini menginstal
bundel aplikasi yang ditandatangani dan dinotarisasi di /Applications; pembaruan aplikasi tetap berada di dalam setiap aplikasi.

contoh (setelah menyimpan https://solstone.app/install.sh sebagai install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

tanpa pilihan, terminal interaktif menampilkan menu komponen.
di linux tanpa terminal, pilih komponen dengan --components.
SOLSTONE_HELP_id
            return
            ;;
        ja)
            cat <<'SOLSTONE_HELP_ja'
LinuxとmacOS用のsolstoneインストーラー

使い方: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (solstoneアプリ、ターミナルを含む)
                       macOS: journal, app
                       allは、このコンピューターで対応しているアプリ一式を選択する
  --all                利用できるコンポーネントをすべて選択する
  --upgrade            このインストーラーがすでに所有元になっているコンポーネントだけをアップデートする
  --uninstall          このインストーラーが所有元のソフトウェアのうち、選択したものを削除する。ジャーナルとデータは残す
  --dry-run            インストールを変更せずに、検証とプレビューを行う
  --list               署名付きリリースのカタログを一覧表示する
  --prefix DIR         インストール先ディレクトリの絶対パス (デフォルト: $HOME/.local)
  --route ROUTE        tree (デフォルト)、package、deb、またはrpm。既存の所有元は変えない
  --lane LANE          release (デフォルト)、staging、またはdev
  --version VERSION    プラットフォームのreleaseを選択する (デフォルト: リリースチャンネルのlatest)
  --origin URL         ダウンロード元 (デフォルト: https://updates.solstone.app)
  --no-start           サービスのセットアップと起動は自分で行う
  --no-path            シェルのPATHの設定は自分で行う
  --no-auto-update     linux: ホームフォルダに新しくインストールするアプリまたはジャーナルで、毎日のアップデートをオフのままにする
  --non-interactive    コンポーネントのメニューを開かない。コンポーネントは明示的に選択する
  --confirm-package-command
                       linuxのパッケージをインストールするコマンドを1つずつ表示し、承認を待つ
  --yes, -y            無人での実行のために受け付ける
  --json               JSONの結果を1つstdoutに、診断をstderrに出力する
  --help, -h           このヘルプを表示する。--jsonを付けるとJSONで返す

Linuxでは、curlまたはwgetと、awk、tar、sha256sum、flockが必要です。
インストーラーは、PATHにあるminisignを使うか、固定されたバージョンのコピーをダウンロードします。
macOSでは、Apple SiliconとmacOS 15以降が必要です。署名と公証を受けた
アプリバンドルを/Applicationsにインストールします。アップデートは、それぞれのアプリの中で行います。

例 (https://solstone.app/install.shをinstall.shとして保存したあと):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

選択を指定しない場合、対話型のターミナルではコンポーネントのメニューが表示されます。
linuxでターミナルがない場合は、--componentsでコンポーネントを選んでください。
SOLSTONE_HELP_ja
            return
            ;;
        ko)
            cat <<'SOLSTONE_HELP_ko'
Linux 및 macOS용 solstone 설치 프로그램

사용법: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (solstone 앱, 터미널 포함)
                       macOS: journal, app
                       all 값은 이 컴퓨터에서 지원되는 앱 묶음을 선택
  --all                사용 가능한 모든 구성 요소 선택
  --upgrade            이 설치 프로그램이 이미 소유한 구성 요소만 업데이트
  --uninstall          이 설치 프로그램이 소유한 소프트웨어 중 선택한 것을 제거, 내 저널과 데이터는 유지
  --dry-run            설치를 변경하지 않고 검증 및 미리보기
  --list               서명된 릴리스 목록 표시
  --prefix DIR         설치 디렉터리의 절대 경로(기본값: $HOME/.local)
  --route ROUTE        tree(기본값), package, deb 또는 rpm. 기존 설치 방식은 그대로 유지
  --lane LANE          release(기본값), staging 또는 dev
  --version VERSION    플랫폼 release 선택(기본값: 채널의 latest)
  --origin URL         다운로드 주소(기본값: https://updates.solstone.app)
  --no-start           서비스 설정/시작을 직접 하도록 남겨 둠
  --no-path            셸 PATH 구성을 직접 하도록 남겨 둠
  --no-auto-update     linux: 홈 폴더에 새로 설치하는 앱이나 저널의 일일 업데이트를 꺼진 상태로 둠
  --non-interactive    구성 요소 메뉴를 열지 않음, 구성 요소를 명시적으로 선택
  --confirm-package-command
                       linux 패키지 설치 명령을 하나씩 표시하고 승인을 기다림
  --yes, -y            무인 실행에서 사용할 수 있음
  --json               stdout에 JSON 결과 하나, stderr에 진단 정보
  --help, -h           이 도움말 표시. --json 옵션과 함께 쓰면 JSON 형식으로 반환

Linux에는 curl 또는 wget, 그리고 awk, tar, sha256sum, flock 도구가 필요합니다.
설치 프로그램은 PATH에 있는 minisign 도구를 사용하거나, 버전이 고정된 사본을 다운로드합니다.
macOS에는 Apple Silicon과 macOS 15 이상이 필요합니다. 서명과 공증을 거친
앱 번들을 /Applications 폴더에 설치하며, 앱 업데이트는 각 앱 안에서 이루어집니다.

예시(https://solstone.app/install.sh 파일을 install.sh 이름으로 저장한 뒤):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

구성 요소를 선택하지 않으면 대화형 터미널에 구성 요소 메뉴가 표시됩니다.
linux에서 터미널 없이 실행할 때는 --components 옵션으로 구성 요소를 선택하세요.
SOLSTONE_HELP_ko
            return
            ;;
        mr)
            cat <<'SOLSTONE_HELP_mr'
Linux आणि macOS साठी solstone इंस्टॉलर

वापर: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (solstone ॲप, टर्मिनल समाविष्ट)
                       macOS: journal, app
                       all या कॉम्प्युटरसाठी सपोर्ट असलेल्या ॲप्सचा संच निवडते
  --all                उपलब्ध असलेले सर्व कॉम्पोनंट निवडा
  --upgrade            आधीच या इंस्टॉलरच्या मालकीचे असलेले कॉम्पोनंटच अपडेट करा
  --uninstall          निवडलेले मालकीचे सॉफ्टवेअर काढून टाका; तुमचे जर्नल आणि डेटा ठेवा
  --dry-run            इंस्टॉलेशन न बदलता पडताळा आणि प्रीव्ह्यू पहा
  --list               स्वाक्षरी केलेले रिलीज कॅटलॉग दाखवा
  --prefix DIR         पूर्ण इंस्टॉल डिरेक्टरी (डीफॉल्ट: $HOME/.local)
  --route ROUTE        tree (डीफॉल्ट), package, deb किंवा rpm; आधीची मालकी कायम ठेवा
  --lane LANE          release (डीफॉल्ट), staging किंवा dev
  --version VERSION    प्लॅटफॉर्म release निवडा (डीफॉल्ट: चॅनलमधील latest)
  --origin URL         डाउनलोड मूळ स्रोत (डीफॉल्ट: https://updates.solstone.app)
  --no-start           सर्व्हिस सेटअप/सुरू करणे तुमच्यावर सोडा
  --no-path            शेल PATH कॉन्फिगरेशन तुमच्यावर सोडा
  --no-auto-update     linux: तुमच्या होम फोल्डरमधील नवीन ॲप किंवा जर्नलसाठी रोजचे अपडेट बंद ठेवा
  --non-interactive    कॉम्पोनंट मेनू कधीही उघडू नका; कॉम्पोनंट स्पष्टपणे निवडा
  --confirm-package-command
                       प्रत्येक linux पॅकेज इंस्टॉलेशन कमांड दाखवा आणि मंजुरीसाठी थांबा
  --yes, -y            स्वयंचलित वापरासाठी स्वीकारले जाते
  --json               stdout वर एक JSON निकाल; stderr वर तपासणी माहिती
  --help, -h           ही मदत दाखवा; --json सह ती JSON म्हणून परत करा

Linux साठी curl किंवा wget, awk, tar, sha256sum आणि flock आवश्यक आहेत.
इंस्टॉलर PATH वरून minisign वापरतो किंवा पिन केलेली कॉपी डाउनलोड करतो.
macOS साठी Apple Silicon आणि macOS 15 किंवा नंतरची आवृत्ती आवश्यक आहे. इंस्टॉलर स्वाक्षरी केलेले,
नोटराइज केलेले ॲप बंडल /Applications मध्ये इंस्टॉल करतो; ॲप अपडेट प्रत्येक ॲपमधूनच होतात.

उदाहरणे (https://solstone.app/install.sh हे install.sh म्हणून सेव्ह केल्यानंतर):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

निवड न केल्यास, इंटरॲक्टिव्ह टर्मिनल कॉम्पोनंट मेनू दाखवते.
linux वर टर्मिनलशिवाय --components ने कॉम्पोनंट निवडा.
SOLSTONE_HELP_mr
            return
            ;;
        vi)
            cat <<'SOLSTONE_HELP_vi'
trình cài đặt solstone cho Linux và macOS

cách dùng: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (ứng dụng solstone, gồm terminal)
                       macOS: journal, app
                       all chọn bộ ứng dụng được hỗ trợ cho máy tính này
  --all                chọn tất cả thành phần có sẵn
  --upgrade            chỉ cập nhật các thành phần đã thuộc trình cài đặt này
  --uninstall          gỡ phần mềm thuộc quyền sở hữu đã chọn; giữ nguyên nhật ký và dữ liệu của bạn
  --dry-run            xác minh và xem trước mà không thay đổi bản cài
  --list               liệt kê danh mục bản phát hành đã ký
  --prefix DIR         thư mục cài đặt tuyệt đối (mặc định: $HOME/.local)
  --route ROUTE        tree (mặc định), package, deb, hoặc rpm; giữ nguyên quyền sở hữu hiện có
  --lane LANE          release (mặc định), staging, hoặc dev
  --version VERSION    chọn release của nền tảng (mặc định: latest trong luồng)
  --origin URL         nguồn tải xuống (mặc định: https://updates.solstone.app)
  --no-start           để bạn tự thiết lập và khởi chạy dịch vụ
  --no-path            để bạn tự cấu hình shell PATH
  --no-auto-update     linux: không bật cập nhật hàng ngày cho ứng dụng hoặc nhật ký mới trong thư mục chính
  --non-interactive    không mở menu thành phần; chọn rõ từng thành phần
  --confirm-package-command
                       hiện từng lệnh cài gói linux và chờ phê duyệt
  --yes, -y            dùng khi chạy tự động không hỏi lại
  --json               một kết quả JSON trên stdout; chẩn đoán trên stderr
  --help, -h           hiện trợ giúp này; kèm --json để trả về dạng JSON

Linux cần curl hoặc wget, awk, tar, sha256sum, và flock.
trình cài đặt dùng minisign trong PATH hoặc tải xuống bản ghim.
macOS yêu cầu Apple Silicon và macOS 15 trở lên. trình cài đặt cài các gói ứng dụng đã ký,
đã được công chứng, vào /Applications; việc cập nhật vẫn diễn ra trong từng ứng dụng.

ví dụ (sau khi lưu https://solstone.app/install.sh thành install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

nếu không chọn trước, terminal tương tác sẽ hiện menu thành phần.
trên linux không có terminal, chọn thành phần bằng --components.
SOLSTONE_HELP_vi
            return
            ;;
    esac
    cat <<'SOLSTONE_HELP'
solstone installer for Linux and macOS

usage: sh install.sh [options]

  --components LIST    Linux: journal, cli, desktop (the solstone app, includes terminal)
                       macOS: journal, app
                       all selects the supported app set for this computer
  --all                select all available components
  --upgrade            update only components already owned by this installer
  --uninstall          remove selected owned software; keep your journal and data
  --dry-run            verify and preview without changing the installation
  --list               list the signed release catalogue
  --prefix DIR         absolute install directory (default: $HOME/.local)
  --route ROUTE        tree (default), package, deb, or rpm; keep existing ownership
  --lane LANE          release (default), staging, or dev
  --version VERSION    select a platform release (default: latest in the lane)
  --origin URL         download origin (default: https://updates.solstone.app)
  --no-start           leave service setup/start to you
  --no-path            leave shell PATH configuration to you
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
  --non-interactive    never open the component menu; select components explicitly
  --confirm-package-command
                       show each linux package installation command and wait for approval
  --yes, -y            accepted for unattended invocations
  --json               one JSON result on stdout; diagnostics on stderr
  --help, -h           show this help; with --json, return it as JSON

Linux requires curl or wget, awk, tar, sha256sum, and flock.
The installer uses minisign from PATH or downloads a pinned copy.
macOS requires Apple Silicon and macOS 15 or later. It installs signed,
notarized app bundles in /Applications; app updates remain inside each app.

examples (after saving https://solstone.app/install.sh as install.sh):
  sh install.sh --components all
  sh install.sh --components cli --non-interactive --json
  sh install.sh --components journal,app
  sh install.sh --upgrade --dry-run --json
  sh install.sh --upgrade
  sh install.sh --components tmux --uninstall --dry-run

without a selection, an interactive terminal shows the component menu.
on linux without a terminal, choose components with --components.
SOLSTONE_HELP
}

parse_args() {
    for arg do [ "$arg" != --json ] || OPT_JSON=1; done
    pa_seen=""
    pa_duplicate=0
    while [ "$#" -gt 0 ]; do
        pa_key=${1%%=*}
        if [ "$pa_key" = --all ]; then pa_key=--components; fi
        case " $pa_seen " in *" $pa_key "*) pa_duplicate=1 ;; esac
        pa_seen="$pa_seen $pa_key"
        case "$1" in
            --components=|--no-start-components=|--lane=|--version=|--route=|--prefix=|--origin=|--pq-verifier=|--pq-trust=|--pq-offer=|--pq-state-dir=)
                report_exit refusal missing-value "$(solstone_msg 280 "${1%=}" "--help")"
                ;;
            --components|--no-start-components|--lane|--version|--route|--prefix|--origin|--pq-verifier|--pq-trust|--pq-offer|--pq-state-dir)
                if [ "$#" -lt 2 ] || [ -z "$2" ]; then
                    report_exit refusal missing-value "$(solstone_msg 280 "$1" "--help")"
                fi
                case "$2" in -*) report_exit refusal missing-value "$(solstone_msg 280 "$1" "--help")" ;; esac
                ;;
        esac
        case "$1" in
            --components)
                OPT_COMPONENTS="$2"
                shift 2
                ;;
            --components=*)
                OPT_COMPONENTS="${1#*=}"
                [ -n "$OPT_COMPONENTS" ] || report_exit refusal missing-value "$(solstone_msg 279 "--components")"
                shift 1
                ;;
            --all)
                OPT_COMPONENTS="all"
                shift 1
                ;;
            --lane)
                OPT_LANE="$2"
                OPT_LANE_EXPLICIT=1
                shift 2
                ;;
            --lane=*)
                OPT_LANE="${1#*=}"
                OPT_LANE_EXPLICIT=1
                shift 1
                ;;
            --version)
                OPT_VERSION="$2"
                shift 2
                ;;
            --version=*)
                OPT_VERSION="${1#*=}"
                shift 1
                ;;
            --route)
                OPT_ROUTE="$2"
                OPT_ROUTE_EXPLICIT=1
                shift 2
                ;;
            --route=*)
                OPT_ROUTE="${1#*=}"
                OPT_ROUTE_EXPLICIT=1
                shift 1
                ;;
            --prefix)
                OPT_PREFIX="$2"
                OPT_PREFIX_EXPLICIT=1
                shift 2
                ;;
            --prefix=*)
                OPT_PREFIX="${1#*=}"
                OPT_PREFIX_EXPLICIT=1
                shift 1
                ;;
            --origin)
                OPT_ORIGIN="$2"
                OPT_ORIGIN_EXPLICIT=1
                shift 2
                ;;
            --origin=*)
                OPT_ORIGIN="${1#*=}"
                OPT_ORIGIN_EXPLICIT=1
                shift 1
                ;;
            --pq-verifier)
                OPT_PQ_VERIFIER="$2"
                shift 2
                ;;
            --pq-verifier=*)
                OPT_PQ_VERIFIER="${1#*=}"
                shift 1
                ;;
            --pq-trust)
                OPT_PQ_TRUST="$2"
                shift 2
                ;;
            --pq-trust=*)
                OPT_PQ_TRUST="${1#*=}"
                shift 1
                ;;
            --pq-offer)
                OPT_PQ_OFFER="$2"
                shift 2
                ;;
            --pq-offer=*)
                OPT_PQ_OFFER="${1#*=}"
                shift 1
                ;;
            --pq-state-dir)
                OPT_PQ_STATE_DIR="$2"
                shift 2
                ;;
            --pq-state-dir=*)
                OPT_PQ_STATE_DIR="${1#*=}"
                shift 1
                ;;
            --upgrade)
                OPT_UPGRADE=1
                shift 1
                ;;
            --dry-run)
                OPT_DRY_RUN=1
                shift 1
                ;;
            --non-interactive)
                OPT_NON_INTERACTIVE=1
                shift 1
                ;;
            --confirm-package-command)
                OPT_CONFIRM_PACKAGE_COMMAND=1
                shift 1
                ;;
            -y|--yes)
                OPT_YES=1
                shift 1
                ;;
            --no-start)
                OPT_NO_START=1
                shift 1
                ;;
            --no-start-components)
                add_no_start_components "$2"
                shift 2
                ;;
            --no-start-components=*)
                add_no_start_components "${1#*=}"
                shift 1
                ;;
            --no-path)
                OPT_NO_PATH=1
                shift 1
                ;;
            --no-auto-update)
                OPT_NO_AUTO_UPDATE=1
                shift 1
                ;;
            --list)
                OPT_LIST=1
                shift 1
                ;;
            --json)
                OPT_JSON=1
                shift 1
                ;;
            --uninstall)
                OPT_UNINSTALL=1
                shift 1
                ;;
            -h|--help)
                if [ "$OPT_JSON" -eq 1 ]; then
                    printf '{"status":"success","root_code":"help","help":%s}\n' "$(json_string "$(print_help)")"
                else
                    print_help
                fi
                exit 0
                ;;
            *)
                _sol_unknown=$(solstone_msg 469 "$1"; printf '%s' x)
                report_exit "refusal" "unknown-argument" "${_sol_unknown%x}"
                ;;
        esac
    done
    if [ -n "$OPT_PQ_VERIFIER" ] || [ -n "$OPT_PQ_TRUST" ] || [ -n "$OPT_PQ_OFFER" ] || [ -n "$OPT_PQ_STATE_DIR" ]; then
        if [ -z "$OPT_PQ_VERIFIER" ] || [ -z "$OPT_PQ_TRUST" ] || [ -z "$OPT_PQ_OFFER" ]; then
            report_exit refusal missing-value "$(solstone_msg 280 "--pq-verifier" "--help")"
        fi
    fi
}

preverify_pq_tree_components() {
    [ "$PQ_ACTIVE" -eq 1 ] || return 0
    pv_list="$1"
    manifest_dir="${SCRATCH_DIR}/manifest"
    pv_manifest_dir="$manifest_dir"
    pv_receipt=$(tree_receipt_path)
    for pv_comp in $pv_list; do
        tree_component_authority "$pv_comp" complete
        if [ "$TREE_CLAIM" -eq 0 ] && [ "$TREE_STATE_PRESENT" -eq 1 ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 461 "$pv_comp")"
        fi
    done
    for pv_comp in $pv_list; do
        if [ "$pv_comp" = "journal" ] || [ "$pv_comp" = "cli" ]; then
            pv_mark="${SCRATCH_DIR}/.pq-preverified.bootstrap.${pv_comp}"
            if [ ! -f "$pv_mark" ]; then
                pv_url=$(cat "${pv_manifest_dir}/components/journal/provenance/bootstrap/url")
                pv_sha=$(cat "${pv_manifest_dir}/components/journal/provenance/bootstrap/sha256")
                pv_contract=$(cat "${pv_manifest_dir}/components/journal/provenance/bootstrap/contract_version")
                if [ "$pv_contract" -lt 2 ]; then
                    report_exit "refusal" "v1-bootstrap-unsupported" "$(solstone_msg 28 "$pv_contract")"
                fi
                pv_jver=$(cat "${pv_manifest_dir}/components/journal/version")
                pv_script="${SCRATCH_DIR}/bootstrap.${pv_comp}.sh"
                fetch_file_with_redirect_check "$pv_url" "$pv_script"
                verify_pq_target "solstone-journal/${OPT_LANE}/${pv_jver}/solstone-journal-${pv_jver}-install.sh" "$pv_script"
                verify_sha256 "$pv_script" "$pv_sha"
                chmod 0755 "$pv_script"
                pv_rev=$(grep '^BOOTSTRAP_REVISION=' "$pv_script" | head -n 1 | cut -d'=' -f2 | tr -d '\r\n ' || echo "1")
                if [ "${pv_rev:-1}" -lt 2 ]; then
                    report_exit "refusal" "v1-bootstrap-unsupported" "$(solstone_msg 29 "$pv_rev")"
                fi
                : > "$pv_mark"
            fi
        else
            if tree_component_converged "$pv_comp" "$pv_manifest_dir" "$pv_receipt"; then
                continue
            fi
            pv_mark="${SCRATCH_DIR}/.pq-preverified.tree.${pv_comp}"
            if [ ! -f "$pv_mark" ]; then
                pv_fn=$(cat "${pv_manifest_dir}/components/${pv_comp}/arches/${HOST_ARCH}/tree/filename")
                pv_sha=$(cat "${pv_manifest_dir}/components/${pv_comp}/arches/${HOST_ARCH}/tree/sha256")
                pv_archive="${SCRATCH_DIR}/${pv_fn}"
                fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/${pv_fn}" "$pv_archive"
                verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${pv_fn}" "$pv_archive"
                verify_sha256 "$pv_archive" "$pv_sha"
                : > "$pv_mark"
            fi
        fi
    done
}

preverify_pq_package_components() {
    [ "$PQ_ACTIVE" -eq 1 ] || return 0
    pv_list="$1"
    pv_manifest_dir="${SCRATCH_DIR}/manifest"
    for pv_comp in $pv_list; do
        pv_mark="${SCRATCH_DIR}/.pq-preverified.pkg.${pv_comp}"
        [ ! -f "$pv_mark" ] || continue
        pv_key="$pv_comp"
        [ "$pv_comp" != "cli" ] || pv_key="journal"
        pv_fn=$(cat "${pv_manifest_dir}/components/${pv_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/filename")
        pv_sha=$(cat "${pv_manifest_dir}/components/${pv_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/sha256")
        pv_path="${SCRATCH_DIR}/${pv_fn}"
        fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/${pv_fn}" "$pv_path"
        verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${pv_fn}" "$pv_path" "$RESOLVED_VERSION"
        verify_sha256 "$pv_path" "$pv_sha"
        : > "$pv_mark"
    done
}

add_no_start_components() {
    ansc_raw=$(printf '%s' "$1" | tr ',' ' ')
    ansc_added=0
    for ansc_c in $ansc_raw; do
        case "$ansc_c" in
            journal|cli|desktop|tmux)
                case " $OPT_NO_START_COMPONENTS " in
                    *" $ansc_c "*) ;;
                    *) OPT_NO_START_COMPONENTS="${OPT_NO_START_COMPONENTS}${OPT_NO_START_COMPONENTS:+ }${ansc_c}" ;;
                esac
                ansc_added=1
                ;;
            *)
                report_exit "refusal" "unknown-component" "$(solstone_msg 471 "$ansc_c")"
                ;;
        esac
    done
    [ "$ansc_added" -eq 1 ] || report_exit refusal missing-value "$(solstone_msg 279 "--no-start-components")"
}

component_no_start() {
    if [ "${ORIG_OPT_NO_START:-$OPT_NO_START}" -eq 1 ]; then
        printf '1'
        return 0
    fi
    case " $OPT_NO_START_COMPONENTS " in
        *" $1 "*) printf '1' ;;
        *) printf '0' ;;
    esac
}

finalize_tree_receipt_complete() {
    ftr_receipt=$(tree_receipt_path)
    [ -f "$ftr_receipt" ] || return 0
    [ "$(receipt_value "$ftr_receipt" solstone phase 2>/dev/null || true)" = "pending" ] || return 0
    ftr_tmp="${ftr_receipt}.final.$$"
    if ! {
        printf "[solstone]\n"
        printf "schema_version=1\n"
        printf "platform_version=%s\n" "$RESOLVED_VERSION"
        printf "lane=%s\n" "$OPT_LANE"
        printf "origin=%s\n" "$OPT_ORIGIN"
        printf "route=tree\n"
        printf "prefix=%s\n" "$OPT_PREFIX"
        printf "arch=%s\n" "$HOST_ARCH"
        printf "verification=%s\n" "$(current_receipt_verification)"
        printf "installer_revision=%s\n" "$INSTALLER_REVISION"
        printf "phase=complete\n"
    } > "$ftr_tmp"; then
        rm -f "$ftr_tmp" 2>/dev/null || true
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 112)"
    fi
    for ftr_comp in journal cli desktop tmux; do
        if receipt_value "$ftr_receipt" "component:${ftr_comp}" role >/dev/null 2>&1; then
            append_receipt_section "$ftr_receipt" "component:${ftr_comp}" "$ftr_tmp" \
                || { rm -f "$ftr_tmp" 2>/dev/null || true; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 66 "$ftr_comp")"; }
        fi
    done
    mv -Tf "$ftr_tmp" "$ftr_receipt" \
        || { rm -f "$ftr_tmp" 2>/dev/null || true; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 43)"; }
}

run_tree_install() {
    tree_pending="$SELECTED_COMPONENTS"
    if [ "$PQ_ACTIVE" -eq 1 ]; then
        preverify_pq_tree_components "$tree_pending"
        pv_first=""
        pv_rest=""
        for pv_comp in $tree_pending; do
            case "$pv_comp" in
                journal|cli) pv_first="${pv_first}${pv_first:+ }${pv_comp}" ;;
                *) pv_rest="${pv_rest}${pv_rest:+ }${pv_comp}" ;;
            esac
        done
        tree_pending="${pv_first}${pv_first:+${pv_rest:+ }}${pv_rest}"
    fi
    rti_saved_no_start="$OPT_NO_START"
    rti_saved_orig="$ORIG_OPT_NO_START"
    rti_saved_more="$TREE_MORE_PENDING"
    ORIG_OPT_NO_START="$OPT_NO_START"
    rti_total=0
    for _tc in $tree_pending; do rti_total=$((rti_total + 1)); done
    rti_idx=0
    for tree_next in $tree_pending; do
        rti_idx=$((rti_idx + 1))
        if [ "$rti_idx" -lt "$rti_total" ] || { [ "${MOVE_DESKTOP_STEP:-0}" -eq 0 ] && [ -n "${PACKAGE_SELECTED_COMPONENTS:-}" ]; }; then
            TREE_MORE_PENDING=1
        else
            TREE_MORE_PENDING=0
        fi
        OPT_NO_START=$(component_no_start "$tree_next")
        SELECTED_COMPONENTS="$tree_next"
        ATTEMPTED_COMPONENTS="${ATTEMPTED_COMPONENTS}${ATTEMPTED_COMPONENTS:+ }${tree_next}"
        rm -rf "${SCRATCH_DIR}/pointer-rollback" "${SCRATCH_DIR}/handler-rollback"
        TREE_CREATED_ROOT=""
        NATIVE_COMMITTED=0
        NATIVE_ATTEMPTED=0
        run_tree_component
        TREE_TXN_ACTIVE=0
        NATIVE_COMMITTED=0
        NATIVE_ATTEMPTED=0
        TREE_CREATED_ROOT=""
        case " $UNCHANGED_COMPONENTS " in
            *" $tree_next "*) ;;
            *) SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${tree_next}" ;;
        esac
    done
    OPT_NO_START="$rti_saved_no_start"
    ORIG_OPT_NO_START="$rti_saved_orig"
    TREE_MORE_PENDING="$rti_saved_more"
    SELECTED_COMPONENTS="$tree_pending"
}

record_journal_pending() {
    rjp_component="$1"
    rjp_version="$2"
    rjp_receipt="$3"
    rjp_prior=""
    if [ -f "$rjp_receipt" ]; then
        case "$(receipt_value "$rjp_receipt" "component:${rjp_component}" status 2>/dev/null || true)" in
            installed) rjp_prior=$(receipt_value "$rjp_receipt" "component:${rjp_component}" version 2>/dev/null || true) ;;
            pending) rjp_prior=$(receipt_value "$rjp_receipt" "component:${rjp_component}" prior_version 2>/dev/null || true) ;;
        esac
    fi
    rjp_tmp="${rjp_receipt}.pending.$$"
    : > "$rjp_tmp" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 110)"
    if [ -f "$rjp_receipt" ] && receipt_value "$rjp_receipt" solstone schema_version >/dev/null 2>&1; then
        append_receipt_section "$rjp_receipt" solstone "$rjp_tmp" \
            || { rm -f "$rjp_tmp"; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 110)"; }
    else
        printf '[solstone]\nschema_version=1\nplatform_version=%s\nlane=%s\norigin=%s\nroute=tree\nprefix=%s\narch=%s\ninstaller_revision=%s\nphase=pending\n' \
            "$RESOLVED_VERSION" "$OPT_LANE" "$OPT_ORIGIN" "$OPT_PREFIX" "$HOST_ARCH" "$INSTALLER_REVISION" >> "$rjp_tmp" \
            || { rm -f "$rjp_tmp"; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 110)"; }
    fi
    for rjp_existing in journal cli desktop tmux; do
        [ "$rjp_existing" != "$rjp_component" ] || continue
        if [ -f "$rjp_receipt" ] && receipt_value "$rjp_receipt" "component:${rjp_existing}" role >/dev/null 2>&1; then
            append_receipt_section "$rjp_receipt" "component:${rjp_existing}" "$rjp_tmp" \
                || { rm -f "$rjp_tmp"; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 66 "$rjp_existing")"; }
        fi
    done
    printf '[component:%s]\nrole=%s\nplatform_version=%s\nlane=%s\norigin=%s\nroute=tree\nprefix=%s\narch=%s\nversion=%s\nprior_version=%s\nstatus=pending\ninstaller_revision=%s\n' \
        "$rjp_component" "$rjp_component" "$RESOLVED_VERSION" "$OPT_LANE" "$OPT_ORIGIN" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "$HOST_ARCH" "$rjp_version" "$rjp_prior" "$INSTALLER_REVISION" >> "$rjp_tmp" \
        || { rm -f "$rjp_tmp"; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 110)"; }
    mark_mutation_started
    mv -Tf "$rjp_tmp" "$rjp_receipt" \
        || { rm -f "$rjp_tmp"; report_exit "refusal" "receipt-write-failed" "$(solstone_msg 85)"; }
}

refuse_unloadable_desktop() {
    rud_exec="$1"
    rud_rc=0
    "$rud_exec" --version >/dev/null 2>&1 || rud_rc=$?
    [ "$rud_rc" -eq 127 ] || return 0
    rud_missing=$(ldd "$rud_exec" 2>/dev/null | awk '/=> not found/ { printf "%s%s", sep, $1; sep=", " }')
    if command -v apt-get >/dev/null 2>&1; then
        rud_how="sudo apt install libglib2.0-bin libgstreamer1.0-0 libpulse0"
    elif command -v dnf >/dev/null 2>&1; then
        rud_how="sudo dnf install glib2 gstreamer1 pulseaudio-libs"
    elif command -v zypper >/dev/null 2>&1; then
        rud_how="sudo zypper install glib2-tools gstreamer libpulse0"
    elif command -v pacman >/dev/null 2>&1; then
        rud_how="sudo pacman -S glib2 gstreamer libpulse"
    else
        rud_how="$(solstone_msg 491)"
    fi
    report_exit "refusal" "runtime-libraries-missing" "$(solstone_msg 406 "${rud_missing:+: $rud_missing}" "$rud_how")"
}

tree_destination_failure() {
    report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
}

verify_tree_executable() {
    exec_path="${1}/bin/${comp_exec_name}"
    [ ! -f "$exec_path" ] && exec_path="${1}/usr/bin/${comp_exec_name}"
    [ ! -f "$exec_path" ] && exec_path="${1}/${comp_exec_name}"
    if [ ! -f "$exec_path" ] && [ "$comp" = desktop ]; then
        comp_wrapper=${comp_archive_fn%.tar.gz}
        exec_path="${1}/${comp_wrapper}/bin/${comp_exec_name}"
    fi
    if [ ! -f "$exec_path" ]; then
        report_exit "refusal" "executable-missing" "$(solstone_msg 151 "$comp_exec_name")"
    fi
    exec_relpath=${exec_path#"$1/"}
    if ! app_tree_relpath_valid "$comp" "$comp_version" "$HOST_ARCH" "$comp_exec_name" "$exec_relpath" \
        || ! app_tree_path_unlinked "$1" "$exec_relpath"; then
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 150 "$comp")"
    fi
    verify_sha256 "$exec_path" "$comp_exec_sha"
    chmod 0755 "$exec_path" || report_exit "refusal" "target-write-failed" "$(solstone_msg 57 "$comp_exec_name")"
}

save_window_inventory() {
    swi_tmp=$(mktemp "$comp_root/.windows.XXXXXXXXXX") || return 1
    if swi_size=$(wc -c < "$manifest_sig") \
        && { printf '%d\n' "$swi_size" && cat "$manifest_sig" "$manifest_file"; } > "$swi_tmp" \
        && mv -Tf -- "$swi_tmp" "$comp_root/.$1.windows"; then
        return 0
    fi
    rm -f -- "$swi_tmp"
    return 1
}

run_tree_install_handler() {
    tree_app_binary="$1"
    tree_app_target="$3"
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_HANDLER_ROOT:-}" ]; then
        h_root="$SOLSTONE_HANDLER_ROOT"
    else
        h_root="${BUNDLED_RUNTIME}/handlers"
    fi
    handler_bin="${h_root}/${comp}/v1/${comp_entrypoint}"
    [ -f "$handler_bin" ] || tree_mutation_failure "handler-missing" "$(solstone_msg 171 "$comp")"
    chmod 0755 "$handler_bin" || tree_mutation_failure "handler-failed" "$(solstone_msg 58 "$comp")"

    handler_no_start="$OPT_NO_START"
    if [ "$2" = unchanged ]; then
        case "$comp" in desktop) handler_unit=solstone-linux ;; *) handler_unit=solstone-tmux ;; esac
        [ ! -f "${HOME}/.config/systemd/user/${handler_unit}.service" ] || handler_no_start=1
    elif [ "$comp" = desktop ] && [ "$comp_identical" -eq 1 ] \
        && [ -f "$HOME/.config/systemd/user/solstone-linux.service" ] \
        && [ "$(readlink "$symlink_target" 2>/dev/null || true)" = "$comp_current/$exec_relpath" ] \
        && [ "$(receipt_value "$receipt_file" component:desktop no_start 2>/dev/null || true)" = 0 ]; then
        handler_no_start=1
    fi

    set -- --prefix "$OPT_PREFIX" --binary "$tree_app_binary" --route tree --role "$comp"
    [ "$handler_no_start" -eq 0 ] || set -- "$@" --no-start
    [ "$OPT_NO_PATH" -eq 0 ] || set -- "$@" --no-path
    if [ "$handler_no_start" -eq 0 ]; then
        printf '%s\n' "$tree_app_binary" > "${SCRATCH_DIR}/handler-rollback/prepared-${comp}" \
            || tree_mutation_failure "handler-failed" "$(solstone_msg 107 "$comp")"
    fi
    mark_mutation_started
    if [ "$HOST_OS" = linux ] && [ "$comp" = desktop ]; then
        save_window_inventory "$tree_app_target" \
            || tree_mutation_failure "target-write-failed" "$(solstone_msg 45 "$comp_root")"
    fi
    if ! SOLSTONE_SERVICE_ROLLBACK="${SCRATCH_DIR}/handler-rollback" \
        "$handler_bin" "$@" >&2; then
        tree_mutation_failure "handler-failed" "$(solstone_msg 170 "$comp")"
    fi
}

run_tree_component() {
    manifest_dir="${SCRATCH_DIR}/manifest"
    for rti_component in $SELECTED_COMPONENTS; do
        tree_component_authority "$rti_component" complete
        if [ "$TREE_CLAIM" -eq 0 ] && [ "$TREE_STATE_PRESENT" -eq 1 ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 461 "$rti_component")"
        fi
    done
    receipt_file=$(tree_receipt_path)
    receipt_dir=$(dirname "$receipt_file")
    mkdir -p "$receipt_dir" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 48 "$receipt_dir")"
    if [ -L "$receipt_file" ] || { [ -e "$receipt_file" ] && [ ! -f "$receipt_file" ]; }; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 460 "$receipt_file")"
    fi
    receipt_probe="${receipt_dir}/.install.conf.probe.$$"
    if ! (umask 077 && : > "$receipt_probe") || ! rm -f "$receipt_probe"; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 451 "$receipt_dir")"
    fi
    handler_path_state_recorded=0
    all_selected_unchanged=1

    for comp in $SELECTED_COMPONENTS; do
        if [ "$comp" = "journal" ] || [ "$comp" = "cli" ]; then
            all_selected_unchanged=0
            b_url=$(cat "${manifest_dir}/components/journal/provenance/bootstrap/url")
            b_sha=$(cat "${manifest_dir}/components/journal/provenance/bootstrap/sha256")
            b_contract=$(cat "${manifest_dir}/components/journal/provenance/bootstrap/contract_version")

            if [ "$b_contract" -lt 2 ]; then
                report_exit "refusal" "v1-bootstrap-unsupported" "$(solstone_msg 28 "$b_contract")"
            fi

            b_script="${SCRATCH_DIR}/bootstrap.${comp}.sh"
            b_component_version=$(cat "${manifest_dir}/components/journal/version")
            if [ "$PQ_ACTIVE" -ne 1 ] || [ ! -f "${SCRATCH_DIR}/.pq-preverified.bootstrap.${comp}" ] || [ ! -x "$b_script" ]; then
                fetch_file_with_redirect_check "$b_url" "$b_script"
                verify_pq_target "solstone-journal/${OPT_LANE}/${b_component_version}/solstone-journal-${b_component_version}-install.sh" "$b_script"
                verify_sha256 "$b_script" "$b_sha"
                chmod 0755 "$b_script"
            fi

            b_rev=$(grep '^BOOTSTRAP_REVISION=' "$b_script" | head -n 1 | cut -d'=' -f2 | tr -d '\r\n ' || echo "1")
            if [ "${b_rev:-1}" -lt 2 ]; then
                report_exit "refusal" "v1-bootstrap-unsupported" "$(solstone_msg 29 "$b_rev")"
            fi

            b_native_receipt="${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt"
            b_reverify_current=
            if [ "$(plain_receipt_value "$b_native_receipt" signature_verification 2>/dev/null || true)" = skipped ]; then
                if [ "$(plain_receipt_value "$b_native_receipt" setup_status 2>/dev/null || true)" = complete ]; then
                    b_reverify_current=$(readlink "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" 2>/dev/null || true)
                fi
                b_archive_sha=$(cat "${manifest_dir}/components/journal/arches/${HOST_ARCH}/tree/sha256")
                b_dest="${JOURNAL_PREFIX:-$OPT_PREFIX}/versions/${b_component_version}-$(printf '%s' "$b_archive_sha" | cut -c1-12)"
                if { [ -e "$b_dest" ] || [ -L "$b_dest" ]; } \
                    && ! grep -Fqx 'BOOTSTRAP_RECOVERS_SKIPPED=1' "$b_script"; then
                    report_exit refusal signature-invalid "$(solstone_msg 422 "https://updates.solstone.app/solstone-journal/install.sh")"
                fi
            fi
            set -- --role "$comp" --prefix "${JOURNAL_PREFIX:-$OPT_PREFIX}" --origin "$OPT_ORIGIN" --lane "$OPT_LANE" --version "$b_component_version"
            if [ "$OPT_NO_START" -eq 1 ] || [ "$STANDALONE_NO_START" -eq 1 ]; then set -- "$@" --no-start; fi
            if [ "$OPT_NO_PATH" -eq 1 ] || [ "$STANDALONE_NO_PATH" -eq 1 ]; then set -- "$@" --no-path; fi
            if [ "$OPT_UPGRADE" -eq 1 ] || [ "$STANDALONE_MOVE" -eq 1 ]; then set -- "$@" --upgrade; fi
            if [ "$PQ_ACTIVE" -eq 1 ]; then
                set -- "$@" --pq-verifier "$PQ_VERIFIER" --pq-trust "$PQ_TRUST" --pq-offer "$PQ_OFFER"
                if [ -n "$PQ_STATE_DIR" ]; then
                    set -- "$@" --pq-state-dir "$PQ_STATE_DIR"
                fi
            fi
            if [ "$STANDALONE_MOVE" -eq 1 ]; then
                MOVE_RECEIPT_SNAPSHOT="${SCRATCH_DIR}/receipt-before-move"
                if [ -f "$receipt_file" ]; then
                    cp -p "$receipt_file" "$MOVE_RECEIPT_SNAPSHOT" \
                        || report_exit refusal receipt-write-failed "$(solstone_msg 56)"
                else
                    MOVE_RECEIPT_SNAPSHOT=""
                fi
                MOVE_RECEIPT_ACTIVE=1
            fi
            b_pq_rcpt_snap=""
            b_pq_cur_before=""
            b_pq_native_before=""
            if [ "$PQ_ACTIVE" -eq 1 ] && [ -f "$receipt_file" ]; then
                b_pq_rcpt_snap="${SCRATCH_DIR}/pq-receipt-before-journal.$$"
                cp -p "$receipt_file" "$b_pq_rcpt_snap" || b_pq_rcpt_snap=""
                b_pq_cur_before=$(readlink "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" 2>/dev/null || true)
                if [ -f "$b_native_receipt" ]; then
                    b_pq_native_before=$(sha256sum "$b_native_receipt" | awk '{print $1}')
                fi
            fi
            record_journal_pending "$comp" "$b_component_version" "$receipt_file"
            NATIVE_ATTEMPTED=1
            b_status=0
            if installer_owns_journal_handoff; then
                SOLSTONE_INSTALL_LANG="$SOLSTONE_HUMAN_LANG" SOLSTONE_INSTALLER_NO_HANDOFF=1 "$b_script" "$@" >&2 || b_status=$?
            else
                SOLSTONE_INSTALL_LANG="$SOLSTONE_HUMAN_LANG" "$b_script" "$@" >&2 || b_status=$?
            fi
            if [ "$b_status" -eq "$JOURNAL_SETUP_MODELS_UNFINISHED" ]; then
                rm -f "${b_pq_rcpt_snap:-}" 2>/dev/null || true
                NATIVE_ATTEMPTED=0
                report_exit "refusal" "setup-failed" "$(journal_models_unfinished_message "$(installed_journal_command "$b_component_version" "${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin")" "$(solstone_msg 342 "install.sh")")"
            fi
            if [ "$b_status" -ne 0 ]; then
                if [ "$PQ_ACTIVE" -eq 1 ] && [ -n "$b_pq_rcpt_snap" ] && [ -f "$b_pq_rcpt_snap" ]; then
                    b_pq_cur_after=$(readlink "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" 2>/dev/null || true)
                    b_pq_native_after=""
                    if [ -f "$b_native_receipt" ]; then
                        b_pq_native_after=$(sha256sum "$b_native_receipt" | awk '{print $1}')
                    fi
                    if [ "$b_pq_cur_after" = "$b_pq_cur_before" ] && [ "$b_pq_native_after" = "$b_pq_native_before" ]; then
                        mv -Tf "$b_pq_rcpt_snap" "$receipt_file" 2>/dev/null || true
                    else
                        rm -f "$b_pq_rcpt_snap" 2>/dev/null || true
                    fi
                fi
                report_exit "refusal" "component-failed" "$(solstone_msg 230)"
            fi
            rm -f "${b_pq_rcpt_snap:-}" 2>/dev/null || true
            if [ "$(plain_receipt_value "$b_native_receipt" signature_verification 2>/dev/null || true)" = skipped ]; then
                report_exit refusal signature-invalid "$(solstone_msg 392)"
            fi
            if [ -n "$b_reverify_current" ] && [ "$(readlink "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" 2>/dev/null || true)" = "$b_reverify_current" ]; then
                JOURNAL_REVERIFIED=1
            fi
            NATIVE_COMMITTED=1

        else
            TREE_TXN_ACTIVE=1
            if [ "$handler_path_state_recorded" -eq 0 ]; then
                record_handler_path_state
                handler_path_state_recorded=1
            fi
            comp_exec_name=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/executable/name")
            comp_entrypoint=$(cat "${manifest_dir}/components/${comp}/install_entrypoint")
            comp_root="${OPT_PREFIX}/opt/solstone/${comp}"
            comp_current="${comp_root}/current"
            symlink_target="${OPT_PREFIX}/bin/${comp_exec_name}"
            record_pointer_state "${comp}.current" "$comp_current"
            record_pointer_state "${comp}.public" "$symlink_target"
            record_prior_service_policy "$comp" "$receipt_file"
            if tree_component_converged "$comp" "$manifest_dir" "$receipt_file"; then
                run_tree_install_handler "$symlink_target" unchanged "$tc_current_target"
                UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${comp}"
                continue
            fi
            all_selected_unchanged=0
            comp_version=$(cat "${manifest_dir}/components/${comp}/version")
            comp_archive_fn=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/filename")
            comp_archive_sha=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/sha256")
            comp_exec_sha=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/executable/sha256")

            archive_path="${SCRATCH_DIR}/${comp_archive_fn}"
            if [ "$PQ_ACTIVE" -ne 1 ] || [ ! -f "${SCRATCH_DIR}/.pq-preverified.tree.${comp}" ] || [ ! -f "$archive_path" ]; then
                fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/${comp_archive_fn}" "$archive_path"
                verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${comp_archive_fn}" "$archive_path"
                verify_sha256 "$archive_path" "$comp_archive_sha"
            fi

            comp_digest12=$(printf "%s" "$comp_archive_sha" | cut -c1-12)
            comp_current_target="${comp_version}-${comp_digest12}"
            comp_dest="${OPT_PREFIX}/opt/solstone/${comp}/${comp_current_target}"
            comp_identical=0
            if [ ! -e "$comp_root" ] && [ ! -L "$comp_root" ]; then
                TREE_CREATED_ROOT="$comp_root"
            fi
            comp_action=install
            if [ -e "$comp_dest" ] || [ -L "$comp_dest" ]; then
                if [ "$PQ_ACTIVE" -eq 1 ]; then
                    if [ -L "$comp_dest" ]; then
                        report_exit refusal digest-mismatch "$(solstone_msg 115 "$comp")"
                    fi
                    if [ -L "$comp_current" ] && [ "$(readlink "$comp_current")" = "$comp_current_target" ]; then
                        comp_action=recheck
                        comp_identical=1
                    else
                        comp_action=replace
                    fi
                elif [ "$(receipt_value "$receipt_file" "component:$comp" verification 2>/dev/null || true)" = "digest-matched; signatures skipped" ]; then
                    comp_action=recheck
                else
                    [ -d "$comp_dest" ] || tree_destination_failure
                    if [ -L "$comp_dest" ]; then
                        report_exit "refusal" "ownership-unknown" "$(solstone_msg 150 "$comp")"
                    fi
                    comp_action=overlay
                fi
            fi

            mkdir -p "$comp_root" || tree_destination_failure
            TREE_STAGE=$(mktemp -d "$comp_root/.stage.XXXXXXXX") || tree_destination_failure
            comp_fresh="$TREE_STAGE/new"
            mkdir "$comp_fresh" || tree_destination_failure
            if ! tar -xzf "$archive_path" -C "$comp_fresh"; then
                if [ "$comp_action" = recheck ]; then
                    report_exit refusal archive-extract-failed "$(solstone_msg 54 "$comp")"
                fi
                report_exit "refusal" "archive-extract-failed" "$(solstone_msg 53 "$comp_archive_fn")"
            fi
            if [ "$comp_action" = recheck ] && { [ -L "$comp_dest" ] || ! diff -qr --no-dereference -- "$comp_fresh" "$comp_dest" >/dev/null 2>&1; }; then
                report_exit refusal digest-mismatch "$(solstone_msg 115 "$comp")"
            fi
            if [ "$comp" = desktop ]; then
                verify_tree_executable "$comp_fresh"
                refuse_unloadable_desktop "$exec_path"
            fi

            case "$comp_action" in
                install) mv -T "$comp_fresh" "$comp_dest" || tree_destination_failure ;;
                replace)
                    mv -T "$comp_dest" "$TREE_STAGE/prior" || tree_destination_failure
                    if ! mv -T "$comp_fresh" "$comp_dest"; then
                        mv -T "$TREE_STAGE/prior" "$comp_dest" 2>/dev/null || true
                        tree_destination_failure
                    fi
                    rm -rf -- "$TREE_STAGE/prior"
                    ;;
                overlay)
                    cleanup_tree_stage || tree_destination_failure
                    tar -xzf "$archive_path" -C "$comp_dest" \
                        || report_exit "refusal" "archive-extract-failed" "$(solstone_msg 53 "$comp_archive_fn")"
                    ;;
                recheck) : ;;
            esac
            cleanup_tree_stage
            verify_tree_executable "$comp_dest"
            if [ -e "$comp_current" ] && [ ! -L "$comp_current" ]; then
                report_exit "refusal" "ownership-conflict" "$(solstone_msg 119 "$comp")"
            fi
            if [ -e "$symlink_target" ] && [ ! -L "$symlink_target" ]; then
                report_exit "refusal" "ownership-conflict" "$(solstone_msg 330 "$symlink_target")"
            fi
            run_tree_install_handler "$exec_path" verified "$comp_current_target"

            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_BEFORE_CURRENT:-0}" = "1" ]; then
                tree_mutation_failure "test-before-current" "$(solstone_msg 166)"
            fi
            current_tmp="${comp_root}/.current.tmp.$$"
            ln -s "$comp_current_target" "$current_tmp" \
                || tree_mutation_failure "pointer-publish-failed" "$(solstone_msg 97 "$comp")"
            if ! mv -Tf "$current_tmp" "$comp_current"; then
                rm -f "$current_tmp" 2>/dev/null || true
                tree_mutation_failure "pointer-publish-failed" "$(solstone_msg 41 "$comp")"
            fi

            mkdir -p "${OPT_PREFIX}/bin" \
                || tree_mutation_failure "target-write-failed" "$(solstone_msg 46 "${OPT_PREFIX}/bin")"
            public_target="${comp_current}/${exec_relpath}"
            if [ ! -L "$symlink_target" ] || [ "$(readlink "$symlink_target")" != "$public_target" ]; then
                ln -s "$public_target" "${symlink_target}.tmp.$$" \
                    || tree_mutation_failure "pointer-publish-failed" "$(solstone_msg 105 "$comp_exec_name")"
                if ! mv -Tf "${symlink_target}.tmp.$$" "$symlink_target"; then
                    rm -f "${symlink_target}.tmp.$$" 2>/dev/null || true
                    tree_mutation_failure "pointer-publish-failed" "$(solstone_msg 42 "$comp_exec_name")"
                fi
            fi

        fi
    done

    if [ "$all_selected_unchanged" -eq 1 ] && [ -n "$UNCHANGED_COMPONENTS" ]; then
        if [ "${TREE_MORE_PENDING:-0}" -eq 1 ] || global_receipt_matches_current "$receipt_file"; then
            return 0
        fi
    fi

    tr_global_phase="complete"
    tr_global_platform_version="$RESOLVED_VERSION"
    if [ "${TREE_MORE_PENDING:-0}" -eq 1 ]; then
        tr_global_phase="pending"
        tr_prior_plat=$(receipt_value "$receipt_file" solstone platform_version 2>/dev/null || true)
        [ -z "$tr_prior_plat" ] || tr_global_platform_version="$tr_prior_plat"
    fi
    receipt_tmp="${receipt_file}.tmp.$$"
    if ! {
        printf "[solstone]\n"
        printf "schema_version=1\n"
        printf "platform_version=%s\n" "$tr_global_platform_version"
        printf "lane=%s\n" "$OPT_LANE"
        printf "origin=%s\n" "$OPT_ORIGIN"
        printf "route=tree\n"
        printf "prefix=%s\n" "$OPT_PREFIX"
        printf "arch=%s\n" "$HOST_ARCH"
        printf "verification=%s\n" "$(current_receipt_verification)"
        printf "installer_revision=%s\n" "$INSTALLER_REVISION"
        printf "phase=%s\n" "$tr_global_phase"
    } > "$receipt_tmp"; then
        tree_receipt_failure "$(solstone_msg 112)"
    fi

    for existing_comp in journal cli desktop tmux; do
        if component_selected "$existing_comp"; then
            continue
        fi
        if [ -f "$receipt_file" ] && receipt_value "$receipt_file" "component:${existing_comp}" role >/dev/null 2>&1; then
            append_receipt_section "$receipt_file" "component:${existing_comp}" "$receipt_tmp" \
                || tree_receipt_failure "$(solstone_msg 66 "$existing_comp")"
        fi
    done

    for comp in $SELECTED_COMPONENTS; do
        if case " $UNCHANGED_COMPONENTS " in *" $comp "*) true ;; *) false ;; esac; then
            append_receipt_section "$receipt_file" "component:${comp}" "$receipt_tmp" \
                || tree_receipt_failure "$(solstone_msg 67 "$comp")"
        else
            c_key="$comp"
            [ "$comp" = "cli" ] && c_key="journal"
            c_version=$(cat "${manifest_dir}/components/${c_key}/version" 2>/dev/null || echo "$RESOLVED_VERSION")
            {
            printf "[component:%s]\n" "$comp"
            printf "role=%s\n" "$comp"
            printf "platform_version=%s\n" "$RESOLVED_VERSION"
            printf "lane=%s\n" "$OPT_LANE"
            printf "origin=%s\n" "$OPT_ORIGIN"
            printf "route=tree\n"
            case "$comp" in
                journal|cli) printf "prefix=%s\n" "${JOURNAL_PREFIX:-$OPT_PREFIX}" ;;
                *) printf "prefix=%s\n" "$OPT_PREFIX" ;;
            esac
            printf "arch=%s\n" "$HOST_ARCH"
            printf "version=%s\n" "$c_version"
            printf "status=installed\n"
            if [ "$comp" = "desktop" ] || [ "$comp" = "tmux" ]; then
                c_exec_name=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/executable/name")
                c_exec_sha=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/executable/sha256")
                c_archive_sha=$(cat "${manifest_dir}/components/${comp}/arches/${HOST_ARCH}/tree/sha256")
                c_digest12=$(printf "%s" "$c_archive_sha" | cut -c1-12)
                c_current="${OPT_PREFIX}/opt/solstone/${comp}/current"
                c_public="${OPT_PREFIX}/bin/${c_exec_name}"
                c_rel=${c_public:+$(readlink "$c_public")}
                c_rel=${c_rel#"${c_current}/"}
                if [ "$comp" = desktop ]; then printf "archive_sha256=%s\n" "$c_archive_sha"; fi
                printf "executable_sha256=%s\n" "$c_exec_sha"
                printf "executable_relpath=%s\n" "$c_rel"
                printf "current=%s\n" "$c_current"
                printf "current_target=%s-%s\n" "$c_version" "$c_digest12"
                printf "public_path=%s\n" "$c_public"
                printf "verification=%s\n" "$(current_receipt_verification)"
                printf "installer_revision=%s\n" "$INSTALLER_REVISION"
                printf "no_start=%s\n" "$OPT_NO_START"
                printf "no_path=%s\n" "$OPT_NO_PATH"
            fi
            } >> "$receipt_tmp" || tree_receipt_failure "$(solstone_msg 111 "$comp")"
        fi
    done
    if [ "$MOVE_DESKTOP_STEP" -eq 1 ] && component_selected desktop; then MOVE_DESKTOP_WRITTEN=1; fi
    mark_mutation_started
    if ! mv -Tf "$receipt_tmp" "$receipt_file"; then
        tree_receipt_failure "$(solstone_msg 43)"
    fi
    if [ "$MOVE_RECEIPT_ACTIVE" -eq 1 ]; then
        MOVE_RECEIPT_ACTIVE=0
        add_notice "$(solstone_msg 488 "${JOURNAL_PREFIX:-$OPT_PREFIX}")"
    fi
}

package_receipt_verification() {
    if [ "$PQ_ACTIVE" -eq 1 ]; then
        printf '%s\n' "minisign+ml-dsa-65"
    elif [ "$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone verification 2>/dev/null || true)" = "digest-matched; signatures skipped" ]; then
        printf '%s\n' "digest-matched; signatures skipped"
    else
        printf '%s\n' minisign
    fi
}

run_package_install() {
    manifest_dir="${SCRATCH_DIR}/manifest"
    init_package_helper
    package_read_receipt
    preverify_pq_package_components "$SELECTED_COMPONENTS"

    rpi_saved_no_start="$OPT_NO_START"
    rpi_saved_orig="$ORIG_OPT_NO_START"
    ORIG_OPT_NO_START="$OPT_NO_START"
    set -- $SELECTED_COMPONENTS
    rpi_total=$#
    rpi_idx=0
    for comp in $SELECTED_COMPONENTS; do
        rpi_idx=$((rpi_idx + 1))
        if [ "$rpi_idx" -lt "$rpi_total" ] || { [ "$MOVE_DESKTOP_STEP" -eq 0 ] && [ "${TMUX_MOVE_ACTIVE:-0}" -eq 1 ]; }; then
            PACKAGE_MORE_PENDING=1
        else
            PACKAGE_MORE_PENDING=0
        fi
        OPT_NO_START=$(component_no_start "$comp")
        ATTEMPTED_COMPONENTS="${ATTEMPTED_COMPONENTS}${ATTEMPTED_COMPONENTS:+ }${comp}"
        PC_PUBLISH_INTENDED=0
        if [ "$comp" = "cli" ]; then
            c_key="journal"
        else
            c_key="$comp"
        fi
        PC_ROLE="$comp"
        PC_ROUTE="$PKG_VARIANT"
        PC_POLICY="start"
        [ "$OPT_NO_START" -eq 0 ] || PC_POLICY="skip-service"
        PC_FILENAME=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/filename")
        PC_SHA=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/sha256")
        PC_BYTES=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/bytes")
        PC_NAME=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name")
        PC_VERSION=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/version")
        PC_ARCH=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/arch")
        PC_BUILD=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${PKG_VARIANT}/payload_build_id")
        package_set_no_prior

        package_query_current "$PC_NAME"
        case "$PQUERY_STATE" in
            CONFIG_FILES) PQUERY_STATE="ABSENT" ;;
        esac

        if [ "$PQUERY_STATE" = "ABSENT" ]; then
            if package_load_section "$PACKAGE_RECEIPT_FILE" "$PC_ROLE" \
                && [ "$PLS_PHASE" = "payload" ] && [ "$PLS_NAME" = "$PC_NAME" ] \
                && [ "$PLS_VERSION" = "$PC_VERSION" ] && [ "$PLS_ARCH" = "$PC_ARCH" ]; then
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 302 "$PC_NAME")"
            fi
            package_set_no_prior
            if package_load_section "$PACKAGE_RECEIPT_FILE" "$PC_ROLE" \
                && [ "$PLS_PHASE" = "intended" ] && [ "$PLS_ROLE" = "$PC_ROLE" ] \
                && [ "$PLS_ROUTE" = "$PC_ROUTE" ] && [ "$PLS_POLICY" = "$PC_POLICY" ] \
                && [ "$PLS_NAME" = "$PC_NAME" ] && [ "$PLS_VERSION" = "$PC_VERSION" ] \
                && [ "$PLS_ARCH" = "$PC_ARCH" ] && [ "$PLS_SHA" = "$PC_SHA" ] && [ "$PLS_BUILD" = "$PC_BUILD" ]; then
                if [ "$PLS_HAS_PRIOR" -eq 1 ]; then
                    PC_HAS_PRIOR=1
                    PC_PRIOR_ROLE="$PLS_PRIOR_ROLE"
                    PC_PRIOR_ROUTE="$PLS_PRIOR_ROUTE"
                    PC_PRIOR_POLICY="$PLS_PRIOR_POLICY"
                    PC_PRIOR_NAME="$PLS_PRIOR_NAME"
                    PC_PRIOR_VERSION="$PLS_PRIOR_VERSION"
                    PC_PRIOR_ARCH="$PLS_PRIOR_ARCH"
                    PC_PRIOR_SHA="$PLS_PRIOR_SHA"
                    PC_PRIOR_BUILD="$PLS_PRIOR_BUILD"
                elif [ "${PLS_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
                    PC_HAS_ADOPT_PRIOR=1
                    PC_ADOPT_PRIOR_ROLE="$PLS_ADOPT_PRIOR_ROLE"
                    PC_ADOPT_PRIOR_ROUTE="$PLS_ADOPT_PRIOR_ROUTE"
                    PC_ADOPT_PRIOR_NAME="$PLS_ADOPT_PRIOR_NAME"
                    PC_ADOPT_PRIOR_VERSION="$PLS_ADOPT_PRIOR_VERSION"
                    PC_ADOPT_PRIOR_ARCH="$PLS_ADOPT_PRIOR_ARCH"
                fi
                PC_PUBLISH_INTENDED=0
            else
                PC_PUBLISH_INTENDED=1
            fi
            package_fetch_install
            package_publish_phase "$PC_ROLE" payload payload
            package_complete_after_payload
            continue
        fi

        if [ "$PQUERY_STATE" = UNCONFIGURED ]; then
            if ! package_load_section "$PACKAGE_RECEIPT_FILE" "$PC_ROLE" || [ "$PLS_PHASE" != intended ] \
                || [ "$PLS_NAME" != "$PC_NAME" ] || [ "$PLS_VERSION" != "$PC_VERSION" ] \
                || [ "$PLS_ARCH" != "$PC_ARCH" ] || [ "$PLS_SHA" != "$PC_SHA" ] || [ "$PLS_BUILD" != "$PC_BUILD" ]; then
                report_exit refusal ownership-unknown "$(solstone_msg 464 "$PC_NAME")"
            fi
            PC_PUBLISH_INTENDED=0
            package_fetch_install
            package_publish_phase "$PC_ROLE" payload payload
            package_complete_after_payload
            continue
        fi
        [ "$PQUERY_STATE" = "INSTALLED" ] || report_exit "refusal" "query-malformed" "$(solstone_msg 312)"
        if [ "$PQUERY_ARCH" != "$PC_ARCH" ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 186 "$PC_NAME" "$PQUERY_ARCH")"
        fi
        package_find_owner "$PACKAGE_RECEIPT_FILE" "$PQUERY_NAME" "$PQUERY_VERSION" "$PQUERY_ARCH"
        if [ "$PFO_COUNT" -eq 0 ] && case " $ADOPT_PACKAGE_COMPONENTS " in *" $PC_ROLE "*) true ;; *) false ;; esac; then
            package_set_no_prior
            PC_PUBLISH_INTENDED=0
            case " $ADOPT_PACKAGE_REPLACE " in
                *" $PC_ROLE "*)
                    PC_HAS_ADOPT_PRIOR=1
                    PC_ADOPT_PRIOR_ROLE="$PC_ROLE"
                    PC_ADOPT_PRIOR_ROUTE="$PKG_VARIANT"
                    PC_ADOPT_PRIOR_NAME="$PQUERY_NAME"
                    PC_ADOPT_PRIOR_VERSION="$PQUERY_VERSION"
                    PC_ADOPT_PRIOR_ARCH="$PQUERY_ARCH"
                    PC_PUBLISH_INTENDED=1
                    package_fetch_install
                    ;;
            esac
            package_publish_phase "$PC_ROLE" payload payload
            package_complete_after_payload
            add_notice "$(solstone_msg 405 "$PC_NAME")"
            continue
        fi
        if [ "$PFO_COUNT" -ne 1 ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 181 "$PC_NAME")"
        fi

        if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } \
            && { [ "$PFO_MATCH" = "target" ] || [ "$PFO_MATCH" = "both" ]; } && [ "$PFO_ROLE" != "$PC_ROLE" ]; then
            report_exit "refusal" "role-conflict" "$(solstone_msg 180 "$PFO_ROLE")"
        fi
        if [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ] || [ "$PC_ROLE" = "desktop" ]; then
            if package_candidate_is_older "$PQUERY_VERSION" "$PC_VERSION"; then
                report_exit "refusal" "downgrade-refused" "$(solstone_msg 188 "$PC_NAME" "$PQUERY_VERSION" "$PC_VERSION")"
            fi
        fi

        case "$PFO_PHASE" in
            complete)
                if package_owner_matches_target; then
                    UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${PC_ROLE}"
                    continue
                fi
                if { [ "$PQ_ACTIVE" -eq 0 ] || [ "$(receipt_value "$PACKAGE_RECEIPT_FILE" solstone verification 2>/dev/null || true)" = "minisign+ml-dsa-65" ]; } \
                    && [ "$PFO_NAME" = "$PC_NAME" ] && [ "$PFO_VERSION" = "$PC_VERSION" ] \
                    && [ "$PFO_ARCH" = "$PC_ARCH" ] && [ "$PFO_SHA" = "$PC_SHA" ] && [ "$PFO_BUILD" = "$PC_BUILD" ]; then
                    package_publish_phase "$PC_ROLE" payload payload
                    package_complete_after_payload
                    continue
                fi
                package_set_prior_from_owner_target
                PC_PUBLISH_INTENDED=1
                package_fetch_install
                package_publish_phase "$PC_ROLE" payload payload
                package_complete_after_payload
                ;;
            intended)
                if package_owner_matches_target; then
                    if [ "$PFO_HAS_PRIOR" -eq 1 ]; then
                        package_set_prior_from_owner_prior
                    elif [ "${PFO_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
                        package_set_adopt_prior_from_owner
                    fi
                    case "$PFO_MATCH" in
                        target|both)
                            package_publish_phase "$PC_ROLE" payload payload
                            package_complete_after_payload
                            ;;
                        prior)
                            if [ "$PFO_HAS_PRIOR" -eq 1 ]; then
                                if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_PRIOR_ROLE" != "$PC_ROLE" ]; then
                                    report_exit "refusal" "role-conflict" "$(solstone_msg 180 "$PFO_PRIOR_ROLE")"
                                fi
                                package_set_prior_from_owner_prior
                            elif [ "${PFO_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
                                if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_ADOPT_PRIOR_ROLE" != "$PC_ROLE" ]; then
                                    report_exit "refusal" "role-conflict" "$(solstone_msg 180 "$PFO_ADOPT_PRIOR_ROLE")"
                                fi
                                package_set_adopt_prior_from_owner
                            fi
                            PC_PUBLISH_INTENDED=0
                            package_fetch_install
                            package_publish_phase "$PC_ROLE" payload payload
                            package_complete_after_payload
                            ;;
                        *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 182 "$PC_NAME")" ;;
                    esac
                elif { [ "$PFO_MATCH" = "prior" ] || [ "$PFO_MATCH" = "both" ]; } && [ "$PFO_HAS_PRIOR" -eq 1 ]; then
                    if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_PRIOR_ROLE" != "$PC_ROLE" ]; then
                        report_exit "refusal" "role-conflict" "$(solstone_msg 180 "$PFO_PRIOR_ROLE")"
                    fi
                    package_set_prior_from_owner_prior
                    PC_PUBLISH_INTENDED=1
                    package_fetch_install
                    package_publish_phase "$PC_ROLE" payload payload
                    package_complete_after_payload
                elif { [ "$PFO_MATCH" = "prior" ] || [ "$PFO_MATCH" = "both" ]; } && [ "${PFO_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
                    if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_ADOPT_PRIOR_ROLE" != "$PC_ROLE" ]; then
                        report_exit "refusal" "role-conflict" "$(solstone_msg 180 "$PFO_ADOPT_PRIOR_ROLE")"
                    fi
                    package_set_adopt_prior_from_owner
                    PC_PUBLISH_INTENDED=1
                    package_fetch_install
                    package_publish_phase "$PC_ROLE" payload payload
                    package_complete_after_payload
                else
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 182 "$PC_NAME")"
                fi
                ;;
            payload)
                if package_owner_matches_target && { [ "$PFO_MATCH" = "target" ] || [ "$PFO_MATCH" = "both" ]; }; then
                    package_complete_after_payload
                else
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 183 "$PC_NAME")"
                fi
                ;;
            *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 184 "$PC_NAME")" ;;
        esac
    done
    OPT_NO_START="$rpi_saved_no_start"
    ORIG_OPT_NO_START="$rpi_saved_orig"
    if [ "$MOVE_DESKTOP_STEP" -eq 0 ] && [ "${TMUX_MOVE_ACTIVE:-0}" -eq 1 ]; then
        PACKAGE_MORE_PENDING=1
    else
        PACKAGE_MORE_PENDING=0
    fi

    all_pkg_selected_unchanged=1
    for psu_comp in $SELECTED_COMPONENTS; do
        case " $UNCHANGED_COMPONENTS " in
            *" $psu_comp "*) ;;
            *) all_pkg_selected_unchanged=0; break ;;
        esac
    done
    if [ "$all_pkg_selected_unchanged" -eq 1 ] && ! package_receipt_records_nothing "$PACKAGE_RECEIPT_FILE"; then
        pgr_sections="${SCRATCH_DIR}/package-receipt-global-sections.$$"
        pgr_staged="${SCRATCH_DIR}/package-receipt-global-refresh.$$"
        : > "$pgr_sections" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 106)"
        for pgr_existing in journal cli desktop tmux; do
            if receipt_value "$PACKAGE_RECEIPT_FILE" "component:${pgr_existing}" role >/dev/null 2>&1; then
                append_receipt_section "$PACKAGE_RECEIPT_FILE" "component:${pgr_existing}" "$pgr_sections" \
                    || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 64 "$pgr_existing")"
            fi
        done
        package_stage_header_for_sections "$pgr_sections" "$pgr_staged" 0 \
            || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 106)"
        cat "$pgr_sections" >> "$pgr_staged" \
            || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 106)"
        if cmp -s "$pgr_staged" "$PACKAGE_RECEIPT_FILE"; then
            rm -f "$pgr_sections" "$pgr_staged" 2>/dev/null || true
            return 0
        fi
        if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_PACKAGE_GLOBAL_REFRESH:-0}" = "1" ]; then
            rm -f "$pgr_sections" "$pgr_staged" 2>/dev/null || true
            report_exit "refusal" "receipt-write-failed" "$(solstone_msg 372)"
        fi
        mark_mutation_started
        pgr_len=$(wc -c < "$pgr_staged" | tr -d '[:space:]')
        if ! pgr_result=$({ printf "WRITE_ETC_RECEIPT %s\n" "$pgr_len"; cat "$pgr_staged"; } | run_pkg_helper); then
            package_protocol_failure "$pgr_result" "receipt-write-failed" "$(solstone_msg 71)"
        fi
        [ "$pgr_result" = "OK" ] || package_protocol_failure "$pgr_result" "receipt-write-failed" "$(solstone_msg 71)"
        cp "$pgr_staged" "$PACKAGE_RECEIPT_FILE" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 96)"
        rm -f "$pgr_sections" "$pgr_staged" 2>/dev/null || true
    fi
    finalize_package_receipt_complete
}

stage_receipt_without_component() {
    srwc_source="$1"
    srwc_component="$2"
    srwc_output="$3"
    : > "$srwc_output" || return 1
    append_receipt_section "$srwc_source" solstone "$srwc_output" || return 1
    SRWC_REMAINING=0
    for srwc_existing in journal cli desktop tmux; do
        [ "$srwc_existing" = "$srwc_component" ] && continue
        if receipt_value "$srwc_source" "component:${srwc_existing}" role >/dev/null 2>&1; then
            append_receipt_section "$srwc_source" "component:${srwc_existing}" "$srwc_output" || return 1
            SRWC_REMAINING=$((SRWC_REMAINING + 1))
        fi
    done
}

publish_tree_uninstall_receipt() {
    ptur_component="$1"
    ptur_receipt=$(tree_receipt_path)
    ptur_next="${ptur_receipt}.tmp.$$"
    stage_receipt_without_component "$ptur_receipt" "$ptur_component" "$ptur_next" \
        || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 114)"
    if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_UNINSTALL_RECEIPT:-}" = "$ptur_component" ]; then
        rm -f "$ptur_next" 2>/dev/null || true
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 74)"
    fi
    mark_mutation_started
    if [ "$SRWC_REMAINING" -eq 0 ]; then
        rm -f "$ptur_next" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 50)"
        rm -f "$ptur_receipt" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 86)"
    elif ! mv -Tf "$ptur_next" "$ptur_receipt"; then
        rm -f "$ptur_next" 2>/dev/null || true
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 74)"
    fi
}

package_publish_without_component() {
    ppwc_component="$1"
    PPWC_RESULT=""
    ppwc_next="${SCRATCH_DIR}/package-uninstall-next.$$"
    stage_receipt_without_component "$PACKAGE_RECEIPT_FILE" "$ppwc_component" "$ppwc_next" || return 1
    if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_UNINSTALL_RECEIPT:-}" = "$ppwc_component" ]; then
        return 1
    fi
    mark_mutation_started
    ppwc_len=$(wc -c < "$ppwc_next" | tr -d '[:space:]')
    PPWC_RESULT=$({ printf "WRITE_ETC_RECEIPT %s\n" "$ppwc_len"; cat "$ppwc_next"; } | run_pkg_helper) || return 1
    [ "$PPWC_RESULT" = "OK" ] || return 1
    cp "$ppwc_next" "$PACKAGE_RECEIPT_FILE" || return 1
    [ "$SRWC_REMAINING" -eq 0 ] || return 0
    PPWC_RESULT=$(printf "DELETE_ETC_RECEIPT\n" | run_pkg_helper) || return 1
    [ "$PPWC_RESULT" = "OK" ] || return 1
    rm -f "$PACKAGE_RECEIPT_FILE" 2>/dev/null || true
}

publish_package_uninstall_receipt() {
    package_publish_without_component "$1" \
        || package_protocol_failure "$PPWC_RESULT" "receipt-write-failed" "$(solstone_msg 70)"
}

remove_journal_path_blocks() {
    rjpb_bin="$1/current/bin"
    for rjpb_file in "${SOLSTONE_PROFILE:-$HOME/.profile}" "$HOME/.bashrc" "$HOME/.zshrc"; do
        [ -f "$rjpb_file" ] || continue
        grep -Fqx '# BEGIN solstone-journal PATH' "$rjpb_file" 2>/dev/null || continue
        rjpb_tmp="${SCRATCH_DIR}/path-block.$$"
        awk -v begin='# BEGIN solstone-journal PATH' -v end='# END solstone-journal PATH' -v bin="$rjpb_bin" '
            $0 == begin { inblock = 1; block = $0 "\n"; ours = 0; next }
            inblock && $0 == end {
                inblock = 0
                if (!ours) printf "%s%s\n", block, $0
                next
            }
            inblock { block = block $0 "\n"; if (index($0, bin "${PATH") || index($0, ":" bin ":")) ours = 1; next }
            { print }
            END { if (inblock) printf "%s", block }
        ' "$rjpb_file" > "$rjpb_tmp" || return 1
        cmp -s "$rjpb_tmp" "$rjpb_file" || cat "$rjpb_tmp" > "$rjpb_file" || return 1
        rm -f "$rjpb_tmp"
    done
    return 0
}

uninstall_tree_component() {
    utc_component="$1"
    ATTEMPTED_COMPONENTS="${ATTEMPTED_COMPONENTS}${ATTEMPTED_COMPONENTS:+ }${utc_component}"
    tree_component_authority "$utc_component" removal
    if [ "$TREE_CLAIM" -eq 0 ]; then
        [ "$TREE_STATE_PRESENT" -eq 0 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 462 "$utc_component")"
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${utc_component}"
        return 0
    fi
    if [ "$RESUME_NATIVE_REMOVAL" -eq 1 ] && [ "$utc_component" = "$PQ_DESKTOP_PENDING" ]; then
        resume_native_removal || desktop_verifier_missing
        TREE_STATE_PRESENT=1
    fi
    if [ "$utc_component" = desktop ] && [ -n "$PQ_RECOVERED" ]; then
        check_desktop_removal || desktop_recovery_missing
        TREE_STATE_PRESENT=1
    fi
    if [ "$TREE_STATE_PRESENT" -eq 0 ]; then
        publish_tree_uninstall_receipt "$utc_component"
        REMOVED_COMPONENTS="${REMOVED_COMPONENTS}${REMOVED_COMPONENTS:+ }${utc_component}"
        SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${utc_component}"
        return 0
    fi
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_HANDLER_ROOT:-}" ]; then
        utc_handlers="$SOLSTONE_HANDLER_ROOT"
    else
        utc_handlers="${BUNDLED_RUNTIME}/handlers"
    fi
    case "$utc_component:$PQ_RECOVERED" in
        desktop:?*) ;;
        journal:*)
            utc_journal=$(installed_journal_launcher "$TREE_JOURNAL_VERSION" "${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin")
            if [ -x "$utc_journal" ] && ! run_installed_journal "${utc_journal%/*}" "$TREE_JOURNAL_VERSION" setup --clean-uninstall --yes --installer-transaction >&2; then
                report_exit "refusal" "handler-failed" "$(solstone_msg 223)"
            fi
            ;;
        desktop:*|tmux:*)
            utc_receipt=$(tree_receipt_path)
            utc_target=$(receipt_value "$utc_receipt" "component:${utc_component}" current_target)
            utc_rel=$(receipt_value "$utc_receipt" "component:${utc_component}" executable_relpath)
            utc_binary="${OPT_PREFIX}/opt/solstone/${utc_component}/${utc_target}/${utc_rel}"
            [ -x "$utc_binary" ] \
                || report_exit "refusal" "handler-missing" "$(solstone_msg 350 "$utc_component")"
            if [ "$utc_component" = desktop ]; then
                if [ -n "$PQ_DESKTOP" ]; then
                    save_desktop_identity || desktop_recovery_missing
                fi
                if [ "$DESKTOP_AUTO" = detach ]; then
                    detach_update_timer desktop || report_exit refusal handler-failed "$(solstone_msg 354 "desktop")"
                fi
            fi
            utc_handler="${utc_handlers}/${utc_component}/v1/uninstall-${utc_component}-service"
            if [ -f "$utc_handler" ]; then
                chmod 0755 "$utc_handler" || report_exit "refusal" "handler-failed" "$(solstone_msg 59 "$utc_component")"
                "$utc_handler" --prefix "$OPT_PREFIX" --binary "$utc_binary" --route tree --role "$utc_component" >&2 \
                    || report_exit "refusal" "handler-failed" "$(solstone_msg 467 "$utc_component")"
            elif [ "$utc_component" = "tmux" ]; then
                "$utc_binary" uninstall-service >&2 \
                    || report_exit "refusal" "handler-failed" "$(solstone_msg 354 "$utc_component")"
            else
                report_exit "refusal" "handler-missing" "$(solstone_msg 468 "$utc_component")"
            fi
            ;;
    esac
    case "$utc_component" in
        journal|cli)
            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_TREE_UNINSTALL_AFTER_PUBLIC:-}" = "$utc_component" ]; then
                report_exit "refusal" "remove-failed" "$(solstone_msg 167)"
            fi
            utc_mark=""
            case "$DESKTOP_AUTO" in
                restore|detach-native)
                    if [ "$PQ_ACTIVE" -eq 1 ] && [ "${JOURNAL_PREFIX:-$OPT_PREFIX}" = "$OPT_PREFIX" ]; then
                        utc_mark="$ipm_data_dir/native-removal"
                        if [ "$RESUME_NATIVE_REMOVAL" -eq 0 ]; then
                            [ -L "$OPT_PREFIX/current" ] || desktop_verifier_missing
                            [ -f "$OPT_PREFIX/install-receipt" ] || desktop_verifier_missing
                            utc_tmp=$(mktemp "$utc_mark.XXXXXX") || desktop_verifier_missing
                            native_removal_identity >"$utc_tmp" || desktop_verifier_missing
                            mv -Tf "$utc_tmp" "$utc_mark" || desktop_verifier_missing
                        fi
                    fi
                    ;;
            esac
            rm -f "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" "${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt" \
                || report_exit "refusal" "remove-failed" "$(solstone_msg 88)"
            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_BEFORE_VERSIONS:-}" = "$utc_component" ]; then
                report_exit "refusal" "remove-failed" "$(solstone_msg 167)"
            fi
            rm -rf "${JOURNAL_PREFIX:-$OPT_PREFIX}/versions" || report_exit "refusal" "remove-failed" "$(solstone_msg 89)"
            if [ -n "$utc_mark" ]; then rm -f "$utc_mark"; fi
            remove_journal_path_blocks "${JOURNAL_PREFIX:-$OPT_PREFIX}" \
                || report_exit "refusal" "remove-failed" "$(solstone_msg 92 "PATH")"
            ;;
        desktop|tmux)
            utc_receipt=$(tree_receipt_path)
            utc_public=$(receipt_value "$utc_receipt" "component:${utc_component}" public_path)
            utc_current=$(receipt_value "$utc_receipt" "component:${utc_component}" current)
            utc_root="${OPT_PREFIX}/opt/solstone/${utc_component}"
            if [ "$utc_component" = desktop ] && [ -n "$PQ_DESKTOP" ]; then
                utc_ids=$(mktemp "$ipm_data_dir/.desktop-removal.XXXXXX") || desktop_recovery_missing
                desktop_removal_ids >"$utc_ids" || desktop_recovery_missing
                    mv -Tf "$utc_ids" "$ipm_data_dir/desktop-removal" || desktop_recovery_missing
            fi
            rm -f "$utc_public" || report_exit "refusal" "remove-failed" "$(solstone_msg 94 "$utc_component")"
            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_TREE_UNINSTALL_AFTER_PUBLIC:-}" = "$utc_component" ]; then
                report_exit "refusal" "remove-failed" "$(solstone_msg 167)"
            fi
            rm -f "$utc_current" || report_exit "refusal" "remove-failed" "$(solstone_msg 91 "$utc_component")"
            rm -rf -- "${utc_root:?}" || report_exit "refusal" "remove-failed" "$(solstone_msg 93 "$utc_component")"
            ;;
    esac
    publish_tree_uninstall_receipt "$utc_component"
    if [ "$utc_component" = desktop ] && [ -n "$ipm_data_dir" ] && { [ -n "$PQ_DESKTOP" ] || [ -n "$PQ_RECOVERED" ]; }; then
        rm -f "$ipm_data_dir/desktop-removal"
    fi
    REMOVED_COMPONENTS="${REMOVED_COMPONENTS}${REMOVED_COMPONENTS:+ }${utc_component}"
    SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${utc_component}"
}

uninstall_package_component() {
    upc_component="$1"
    ATTEMPTED_COMPONENTS="${ATTEMPTED_COMPONENTS}${ATTEMPTED_COMPONENTS:+ }${upc_component}"
    package_component_authority "$upc_component" removal
    if [ "$PACKAGE_CLAIM" -eq 0 ]; then
        [ "$PACKAGE_STATE_PRESENT" -eq 0 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 322 "$upc_component")"
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${upc_component}"
        return 0
    fi
    package_load_section "$PACKAGE_RECEIPT_FILE" "$upc_component" \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 317 "$upc_component")"
    upc_name="$PLS_NAME"
    package_query_current "$upc_name"
    if [ "$PQUERY_STATE" != "ABSENT" ]; then
        mark_mutation_started
        if [ "$upc_component" = "journal" ]; then
            if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then upc_bin="${SOLSTONE_FAKE_ROOT}/usr/bin"; else upc_bin=/usr/bin; fi
            upc_journal=$(installed_journal_launcher "$PQUERY_VERSION" "$upc_bin")
            [ ! -x "$upc_journal" ] || run_installed_journal "${upc_journal%/*}" "$PQUERY_VERSION" setup --clean-uninstall --yes --installer-transaction >&2 \
                || report_exit "refusal" "handler-failed" "$(solstone_msg 223)"
        fi
        case "$upc_component" in
            desktop|tmux) package_app_service "$upc_component" uninstall-service ;;
        esac
        if ! upc_result=$(printf "REMOVE_PKG %s %s\n" "$PKG_VARIANT" "$upc_name" | run_pkg_helper); then
            mark_mutation_ambiguous
            package_protocol_failure "$upc_result" "package-remove-failed" "$(solstone_msg 90 "$upc_name")"
        fi
        [ "$upc_result" = "OK" ] || { mark_mutation_ambiguous; package_protocol_failure "$upc_result" "package-remove-failed" "$(solstone_msg 90 "$upc_name")"; }
        package_query_current "$upc_name"
        { [ "$PQUERY_STATE" = "ABSENT" ] || [ "$PQUERY_STATE" = "CONFIG_FILES" ]; } || report_exit "refusal" "package-remove-failed" "$(solstone_msg 320 "$upc_name")"
    fi
    publish_package_uninstall_receipt "$upc_component"
    REMOVED_COMPONENTS="${REMOVED_COMPONENTS}${REMOVED_COMPONENTS:+ }${upc_component}"
    SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${upc_component}"
}

remove_word() {
    rw_out=""
    for rw_item in $1; do
        [ "$rw_item" = "$2" ] || rw_out="${rw_out}${rw_out:+ }${rw_item}"
    done
    printf '%s' "$rw_out"
}

move_say() {
    printf '%s\n' "$1" >&2
}

settle_empty_package_receipt() {
    szb_receipt=$(package_receipt_path)
    package_receipt_records_nothing "$szb_receipt" || return 0
    if [ "$PACKAGE_HELPER_READY" -eq 1 ]; then
        mark_mutation_started
        if szb_result=$(printf "DELETE_ETC_RECEIPT\n" | run_pkg_helper) && [ "$szb_result" = "OK" ]; then
            return 0
        fi
    fi
    solstone_msg 21 "$szb_receipt" >&2
}

refresh_receipt_headers() {
    refresh_tree_receipt_header
    refresh_package_receipt_header
}

refresh_tree_receipt_header() {
    rrh_verification=$(current_receipt_verification)
    rrh_tree=$(tree_receipt_path)
    if [ -f "$rrh_tree" ] && [ ! -L "$rrh_tree" ] && [ -s "$rrh_tree" ]; then
        rrh_prefix=$(receipt_value "$rrh_tree" solstone prefix 2>/dev/null) || rrh_prefix=""
        if [ -z "$rrh_prefix" ]; then
            for rrh_component in journal cli desktop tmux; do
                rrh_prefix=$(receipt_value "$rrh_tree" "component:${rrh_component}" prefix 2>/dev/null) && break
                rrh_prefix=""
            done
        fi
        [ -n "$rrh_prefix" ] || rrh_prefix="$OPT_PREFIX"
        rrh_phase=$(receipt_value "$rrh_tree" solstone phase 2>/dev/null) || rrh_phase="complete"
        rrh_next="${rrh_tree}.tmp.$$"
        if ! printf '[solstone]\nschema_version=1\nplatform_version=%s\nlane=%s\norigin=%s\nroute=tree\nprefix=%s\narch=%s\nverification=%s\ninstaller_revision=%s\nphase=%s\n' \
            "$RESOLVED_VERSION" "$OPT_LANE" "$OPT_ORIGIN" "$rrh_prefix" "$HOST_ARCH" "$rrh_verification" "$INSTALLER_REVISION" "$rrh_phase" > "$rrh_next"; then
            rm -f "$rrh_next" 2>/dev/null || true
            report_exit "refusal" "receipt-write-failed" "$(solstone_msg 113)"
        fi
        for rrh_component in journal cli desktop tmux; do
            if receipt_value "$rrh_tree" "component:${rrh_component}" role >/dev/null 2>&1; then
                if ! append_receipt_section "$rrh_tree" "component:${rrh_component}" "$rrh_next"; then
                    rm -f "$rrh_next" 2>/dev/null || true
                    report_exit "refusal" "receipt-write-failed" "$(solstone_msg 66 "$rrh_component")"
                fi
            fi
        done
        if cmp -s "$rrh_next" "$rrh_tree"; then
            rm -f "$rrh_next" 2>/dev/null || true
        elif ! mv -Tf "$rrh_next" "$rrh_tree"; then
            rm -f "$rrh_next" 2>/dev/null || true
            report_exit "refusal" "receipt-write-failed" "$(solstone_msg 73)"
        fi
    fi
}

align_tree_receipt_with_package() {
    atr_prefix=$(receipt_value "$(tree_receipt_path)" solstone prefix 2>/dev/null) || return 0
    [ -n "$atr_prefix" ] && ( : >> "${atr_prefix}/.solstone-platform.lock" ) 2>/dev/null || return 0
    exec 7>>"${atr_prefix}/.solstone-platform.lock"
    if flock -n 7 && tree_receipt_can_take_this_release; then
        refresh_tree_receipt_header
    fi
    exec 7>&-
}

tree_receipt_can_take_this_release() {
    trc_tree=$(tree_receipt_path)
    [ "$(receipt_value "$trc_tree" solstone lane 2>/dev/null)" = "$OPT_LANE" ] \
        && [ "$(receipt_value "$trc_tree" solstone phase 2>/dev/null)" = complete ] || return 1
    for trc_component in journal cli desktop tmux; do
        receipt_value "$trc_tree" "component:${trc_component}" role >/dev/null 2>&1 || continue
        [ "$(receipt_value "$trc_tree" "component:${trc_component}" status 2>/dev/null)" = installed ] || return 1
        case "$trc_component" in
            journal|cli) semver_is_older "$(receipt_value "$trc_tree" "component:${trc_component}" version 2>/dev/null)" 2.0.82 && return 1 ;;
        esac
    done
    return 0
}

refresh_package_receipt_header() {
    rrh_package=$(package_receipt_path)
    if [ -f "$rrh_package" ] && [ ! -L "$rrh_package" ] && ! package_receipt_records_nothing "$rrh_package"; then
        init_package_helper
        package_read_receipt
        rrh_sections="${SCRATCH_DIR}/package-receipt-header-sections.$$"
        rrh_next="${SCRATCH_DIR}/package-receipt-header.$$"
        : > "$rrh_sections" \
            || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 109)"
        for rrh_component in journal cli desktop tmux; do
            if receipt_value "$PACKAGE_RECEIPT_FILE" "component:${rrh_component}" role >/dev/null 2>&1; then
                append_receipt_section "$PACKAGE_RECEIPT_FILE" "component:${rrh_component}" "$rrh_sections" \
                    || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 65 "$rrh_component")"
            fi
        done
        package_stage_header_for_sections "$rrh_sections" "$rrh_next" 0 \
            || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 109)"
        cat "$rrh_sections" >> "$rrh_next" \
            || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 109)"
        if ! cmp -s "$rrh_next" "$PACKAGE_RECEIPT_FILE"; then
            mark_mutation_started
            rrh_len=$(wc -c < "$rrh_next" | tr -d '[:space:]')
            if ! rrh_result=$({ printf "WRITE_ETC_RECEIPT %s\n" "$rrh_len"; cat "$rrh_next"; } | run_pkg_helper); then
                package_protocol_failure "$rrh_result" "receipt-write-failed" "$(solstone_msg 72)"
            fi
            [ "$rrh_result" = "OK" ] || package_protocol_failure "$rrh_result" "receipt-write-failed" "$(solstone_msg 72)"
            cp "$rrh_next" "$PACKAGE_RECEIPT_FILE" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 95)"
        fi
        rm -f "$rrh_sections" "$rrh_next" 2>/dev/null || true
    fi
}

move_scope_options() {
    MOVE_SAVED_PREFIX="$OPT_PREFIX"
    MOVE_SAVED_NO_START="$OPT_NO_START"
    MOVE_SAVED_NO_PATH="$OPT_NO_PATH"
    MOVE_SAVED_SELECTED="$SELECTED_COMPONENTS"
    MOVE_SAVED_EXTRA="$PKG_EXTRA_OPT"
    OPT_PREFIX="$1"
    OPT_NO_START="$2"
    OPT_NO_PATH="$3"
    MOVE_DESKTOP_STEP=1
}

move_restore_options() {
    [ "$MOVE_DESKTOP_STEP" -eq 1 ] || return 0
    OPT_PREFIX="$MOVE_SAVED_PREFIX"
    OPT_NO_START="$MOVE_SAVED_NO_START"
    OPT_NO_PATH="$MOVE_SAVED_NO_PATH"
    SELECTED_COMPONENTS="$MOVE_SAVED_SELECTED"
    PKG_EXTRA_OPT="$MOVE_SAVED_EXTRA"
    MOVE_DESKTOP_STEP=0
}

desktop_config_exists() {
    [ ! -e "${HOME}/.config/solstone-linux/config.json" ] || return 0
    case "${XDG_CONFIG_HOME:-}" in
        /*) [ ! -e "${XDG_CONFIG_HOME}/solstone-linux/config.json" ] || return 0 ;;
    esac
    command -v systemctl >/dev/null 2>&1 || return 1
    dce_manager=$(systemctl --user show-environment 2>/dev/null) || return 1
    dce_manager=$(printf '%s\n' "$dce_manager" | sed -n 's/^XDG_CONFIG_HOME=//p')
    case "$dce_manager" in
        /*) [ ! -e "${dce_manager}/solstone-linux/config.json" ] || return 0 ;;
    esac
    return 1
}

handle_tmux_move() {
    [ "$OPT_UPGRADE" -eq 1 ] && [ "$catalogue_has_tmux" -eq 0 ] || return 0
    case " $TREE_SELECTED_COMPONENTS $PACKAGE_SELECTED_COMPONENTS " in
        *" tmux "*) ;;
        *) return 0 ;;
    esac
    htm_tree=$(tree_receipt_path)
    htm_package=$(package_receipt_path)
    case " $TREE_SELECTED_COMPONENTS " in
        *" tmux "*)
            TMUX_OLD_ROUTE="tree"
            TMUX_OLD_PREFIX=$(receipt_value "$htm_tree" component:tmux prefix 2>/dev/null) || TMUX_OLD_PREFIX="$OPT_PREFIX"
            htm_tmux_no_start=$(receipt_value "$htm_tree" component:tmux no_start 2>/dev/null) || htm_tmux_no_start=0
            htm_tmux_no_path=$(receipt_value "$htm_tree" component:tmux no_path 2>/dev/null) || htm_tmux_no_path=0
            ;;
        *)
            TMUX_OLD_ROUTE="$PKG_VARIANT"
            TMUX_OLD_PREFIX="$OPT_PREFIX"
            htm_tmux_no_start=0
            if [ "$(receipt_value "$htm_package" component:tmux service_policy 2>/dev/null)" = "skip-service" ]; then
                htm_tmux_no_start=1
            fi
            htm_tmux_no_path="$OPT_NO_PATH"
            TMUX_OLD_PKG_NAME=$(receipt_value "$htm_package" component:tmux package_name 2>/dev/null) || TMUX_OLD_PKG_NAME="solstone-tmux"
            ;;
    esac
    [ "$htm_tmux_no_start" = 1 ] || htm_tmux_no_start=0
    [ "$htm_tmux_no_path" = 1 ] || htm_tmux_no_path=0
    TREE_SELECTED_COMPONENTS=$(remove_word "$TREE_SELECTED_COMPONENTS" tmux)
    PACKAGE_SELECTED_COMPONENTS=$(remove_word "$PACKAGE_SELECTED_COMPONENTS" tmux)
    TMUX_MOVE_STATUS="kept"

    if [ "$(id -u)" -eq 0 ]; then
        TMUX_MOVE_REASON="root"
        TMUX_MOVE_NO_REMEDY=1
        MOVE_ROOT_MESSAGE="$(solstone_msg 364)"
        move_say "$(solstone_msg 364)"
        return 0
    fi

    if [ -f "$htm_tree" ] && receipt_value "$htm_tree" component:desktop role >/dev/null 2>&1; then
        MOVE_DESKTOP_ROUTE="tree"
        MOVE_DESKTOP_PREFIX=$(receipt_value "$htm_tree" component:desktop prefix 2>/dev/null) || MOVE_DESKTOP_PREFIX="$OPT_PREFIX"
        MOVE_DESKTOP_NO_START=$(receipt_value "$htm_tree" component:desktop no_start 2>/dev/null) || MOVE_DESKTOP_NO_START="$OPT_NO_START"
        MOVE_DESKTOP_NO_PATH=$(receipt_value "$htm_tree" component:desktop no_path 2>/dev/null) || MOVE_DESKTOP_NO_PATH="$OPT_NO_PATH"
    elif [ -f "$htm_package" ] && receipt_value "$htm_package" component:desktop role >/dev/null 2>&1; then
        MOVE_DESKTOP_ROUTE="$PKG_VARIANT"
        MOVE_DESKTOP_PREFIX="$OPT_PREFIX"
        MOVE_DESKTOP_NO_START=0
        if [ "$(receipt_value "$htm_package" component:desktop service_policy 2>/dev/null)" = "skip-service" ]; then
            MOVE_DESKTOP_NO_START=1
        fi
        MOVE_DESKTOP_NO_PATH="$OPT_NO_PATH"
    else
        MOVE_DESKTOP_FRESH=1
        MOVE_DESKTOP_ROUTE="$TMUX_OLD_ROUTE"
        MOVE_DESKTOP_PREFIX="$TMUX_OLD_PREFIX"
        MOVE_DESKTOP_NO_START="$htm_tmux_no_start"
        MOVE_DESKTOP_NO_PATH="$htm_tmux_no_path"
    fi
    [ "$MOVE_DESKTOP_NO_START" = 1 ] || MOVE_DESKTOP_NO_START=0
    [ "$MOVE_DESKTOP_NO_PATH" = 1 ] || MOVE_DESKTOP_NO_PATH=0

    if [ ! -d "${manifest_dir}/components/desktop/arches/${HOST_ARCH}/${MOVE_DESKTOP_ROUTE}" ]; then
        MOVE_DESKTOP_ROUTE=""
        MOVE_DESKTOP_FRESH=0
        TMUX_MOVE_REASON="unavailable"
        TMUX_MOVE_NO_REMEDY=1
        MOVE_ROOT_MESSAGE="$(solstone_msg 365)"
        move_say "$(solstone_msg 365)"
        return 0
    fi

    htm_consent=0
    if [ "$OPT_YES" -eq 1 ]; then
        htm_consent=1
    elif [ "$OPT_NON_INTERACTIVE" -eq 0 ] && { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
        _sol_saved_lang=$SOLSTONE_LANG
        SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG
        {
            if [ "$MOVE_DESKTOP_FRESH" -eq 1 ]; then
                printf '\n%s\n' "$(solstone_msg 420)"
            else
                printf '\n%s\n' "$(solstone_msg 421)"
            fi
            if ! desktop_config_exists; then
                printf '%s\n' "$(solstone_msg 292)"
            fi
            printf '%s' "$(solstone_msg 275 "yes" "no")"
        } > /dev/tty
        SOLSTONE_LANG=$_sol_saved_lang
        if read -r htm_reply < /dev/tty && [ "$htm_reply" = "yes" ]; then
            htm_consent=1
        fi
    fi
    if [ "$htm_consent" -eq 0 ]; then
        MOVE_DESKTOP_ROUTE=""
        MOVE_DESKTOP_FRESH=0
        TMUX_MOVE_REASON="declined"
        MOVE_ROOT_MESSAGE="$(solstone_msg 361)"
        return 0
    fi

    TMUX_MOVE_ACTIVE=1
    TMUX_MOVE_FRESH_DESKTOP="$MOVE_DESKTOP_FRESH"
    if [ "$MOVE_DESKTOP_FRESH" -eq 1 ] && is_headless_session; then
        HEADLESS_FRESH_MOVE=1
    fi
    TREE_SELECTED_COMPONENTS=$(remove_word "$TREE_SELECTED_COMPONENTS" desktop)
    PACKAGE_SELECTED_COMPONENTS=$(remove_word "$PACKAGE_SELECTED_COMPONENTS" desktop)
    case " $REPORT_COMPONENTS " in
        *" desktop "*) ;;
        *) REPORT_COMPONENTS="${REPORT_COMPONENTS}${REPORT_COMPONENTS:+ }desktop" ;;
    esac
    case "$OPT_ROUTE:$MOVE_DESKTOP_ROUTE" in
        tree:deb|tree:rpm|deb:tree|rpm:tree) OPT_ROUTE="mixed" ;;
    esac
}

create_tmux_marker() {
    ctm_dir="$HOME"
    for ctm_part in .local share solstone-linux; do
        ctm_dir="${ctm_dir}/${ctm_part}"
        if [ ! -d "$ctm_dir" ]; then
            mkdir -m 0700 "$ctm_dir" 2>/dev/null || [ -d "$ctm_dir" ] || return 1
        fi
    done
    ctm_file="${ctm_dir}/desktop-capture-off"
    if [ -e "$ctm_file" ] || [ -L "$ctm_file" ]; then
        [ -f "$ctm_file" ] && [ ! -L "$ctm_file" ]
        return
    fi
    ( umask 077 && : > "$ctm_file" ) 2>/dev/null || return 1
    TMUX_MARKER_FILE="$ctm_file"
}

move_install_desktop() {
    move_scope_options "$MOVE_DESKTOP_PREFIX" "$MOVE_DESKTOP_NO_START" "$MOVE_DESKTOP_NO_PATH"
    SELECTED_COMPONENTS="desktop"
    if [ "$MOVE_DESKTOP_ROUTE" = "tree" ]; then
        if [ "$OPT_PREFIX" != "$MOVE_SAVED_PREFIX" ]; then
            mkdir -p "$OPT_PREFIX" 2>/dev/null || true
            exec 7>>"${OPT_PREFIX}/.solstone-platform.lock"
            flock -n 7 || report_exit "refusal" "tree-locked" "$(solstone_msg 24 "$OPT_PREFIX")"
        fi
        run_tree_install
        MOVE_DESKTOP_BIN=$(receipt_value "$(tree_receipt_path)" component:desktop public_path 2>/dev/null) \
            || MOVE_DESKTOP_BIN="${OPT_PREFIX}/bin/solstone-linux"
    else
        [ "$HEADLESS_FRESH_MOVE" -eq 0 ] || PKG_EXTRA_OPT="no-weak-deps"
        run_package_install
        MOVE_DESKTOP_BIN="/usr/bin/solstone-linux"
        if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then
            MOVE_DESKTOP_BIN="${SOLSTONE_FAKE_ROOT}/usr/bin/solstone-linux"
        fi
    fi
    move_restore_options
}

remove_moved_tree_tmux() {
    rmt_saved_prefix="$OPT_PREFIX"
    OPT_PREFIX="$TMUX_OLD_PREFIX"
    rmt_status=0
    rmt_receipt=$(tree_receipt_path)
    rmt_public=$(receipt_value "$rmt_receipt" component:tmux public_path 2>/dev/null) || rmt_status=1
    rmt_current=$(receipt_value "$rmt_receipt" component:tmux current 2>/dev/null) || rmt_status=1
    rmt_target=$(receipt_value "$rmt_receipt" component:tmux current_target 2>/dev/null) || rmt_status=1
    rmt_rel=$(receipt_value "$rmt_receipt" component:tmux executable_relpath 2>/dev/null) || rmt_status=1
    rmt_root="${OPT_PREFIX}/opt/solstone/tmux"
    if [ "$rmt_status" -eq 0 ]; then
        rmt_binary="${rmt_root}/${rmt_target}/${rmt_rel}"
        if [ -x "$rmt_binary" ]; then
            if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_HANDLER_ROOT:-}" ]; then
                rmt_handler="${SOLSTONE_HANDLER_ROOT}/tmux/v1/uninstall-tmux-service"
            else
                rmt_handler="${BUNDLED_RUNTIME}/handlers/tmux/v1/uninstall-tmux-service"
            fi
            if [ -f "$rmt_handler" ]; then
                { chmod 0755 "$rmt_handler" && "$rmt_handler" --prefix "$OPT_PREFIX" --binary "$rmt_binary" --route tree --role tmux >&2; } || rmt_status=1
            else
                "$rmt_binary" uninstall-service >&2 || rmt_status=1
            fi
        elif [ -e "$rmt_root" ] || [ -L "$rmt_root" ] || [ -e "$rmt_public" ] || [ -L "$rmt_public" ]; then
            rmt_status=1
        fi
    fi
    if [ "$rmt_status" -eq 0 ]; then
        rm -f "$rmt_public" "$rmt_current" 2>/dev/null || rmt_status=1
    fi
    if [ "$rmt_status" -eq 0 ]; then
        rm -rf -- "${rmt_root:?}" 2>/dev/null || rmt_status=1
    fi
    if [ "$rmt_status" -eq 0 ]; then
        rmt_next="${rmt_receipt}.tmp.$$"
        if ! stage_receipt_without_component "$rmt_receipt" tmux "$rmt_next" \
            || { [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_UNINSTALL_RECEIPT:-}" = "tmux" ]; }; then
            rm -f "$rmt_next" 2>/dev/null || true
            rmt_status=1
        elif [ "$SRWC_REMAINING" -eq 0 ]; then
            rm -f "$rmt_next" "$rmt_receipt" 2>/dev/null || rmt_status=1
        elif ! mv -Tf "$rmt_next" "$rmt_receipt"; then
            rm -f "$rmt_next" 2>/dev/null || true
            rmt_status=1
        fi
    fi
    OPT_PREFIX="$rmt_saved_prefix"
    return "$rmt_status"
}

remove_moved_package_tmux() {
    if [ "$OPT_CONFIRM_PACKAGE_COMMAND" -eq 1 ]; then
        case "$PKG_VARIANT" in
            deb) rmp_cmd="dpkg -r ${TMUX_OLD_PKG_NAME}" ;;
            *) rmp_cmd="rpm -e ${TMUX_OLD_PKG_NAME}" ;;
        esac
        rmp_tty=0
        if [ "$OPT_JSON" -eq 0 ] && { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then rmp_tty=1; fi
        if [ "$rmp_tty" -eq 1 ]; then printf '%s\n' "$rmp_cmd" > /dev/tty; else printf '%s\n' "$rmp_cmd" >&2; fi
        if [ "$OPT_YES" -eq 0 ]; then
            [ "$OPT_NON_INTERACTIVE" -eq 0 ] || return 1
            { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1 || return 1
            if [ "$rmp_tty" -eq 1 ]; then
                printf '%s\n' "$(SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 343 "yes" "no")" > /dev/tty
            else
                printf '%s\n' "$(solstone_msg 343 "yes" "no")" >&2
            fi
            read -r rmp_reply < /dev/tty && [ "$rmp_reply" = "yes" ] || return 1
        fi
    fi
    init_package_helper
    package_read_receipt
    package_query_current "$TMUX_OLD_PKG_NAME"
    if [ "$PQUERY_STATE" != "ABSENT" ] && [ "$PQUERY_STATE" != "CONFIG_FILES" ]; then
        rmp_binary="/usr/bin/solstone-tmux"
        if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then
            rmp_binary="${SOLSTONE_FAKE_ROOT}/usr/bin/solstone-tmux"
        fi
        [ -x "$rmp_binary" ] || return 1
        mark_mutation_started
        "$rmp_binary" uninstall-service >&2 || return 1
        rmp_result=$(printf "REMOVE_PKG %s %s\n" "$PKG_VARIANT" "$TMUX_OLD_PKG_NAME" | run_pkg_helper) || { mark_mutation_ambiguous; return 1; }
        [ "$rmp_result" = "OK" ] || { mark_mutation_ambiguous; return 1; }
        package_query_current "$TMUX_OLD_PKG_NAME"
        { [ "$PQUERY_STATE" = "ABSENT" ] || [ "$PQUERY_STATE" = "CONFIG_FILES" ]; } || return 1
    fi
    package_publish_without_component tmux
}

run_tmux_move() {
    TMUX_MOVE_STATUS="kept"
    TMUX_MOVE_REASON="desktop-failed"
    check_var="tree"
    [ "$MOVE_DESKTOP_ROUTE" = "tree" ] || check_var="$PKG_VARIANT"
    rtm_verifier=$(cat "${manifest_dir}/components/desktop/arches/${HOST_ARCH}/${check_var}/authority/verifier_id" 2>/dev/null || echo "")
    if [ "$rtm_verifier" != "minisign:${DESKTOP_KEY_ID}" ]; then
        report_exit "refusal" "pin-mismatch" "$(solstone_msg 277 "verifier_id" "$rtm_verifier" "minisign" "${DESKTOP_KEY_ID}")"
    fi
    [ "$DESKTOP_PREFLIGHT_DONE" -eq 1 ] || preflight_desktop_authority
    if [ "$check_var" != "tree" ] && [ "$TEST_SEAM" -eq 0 ]; then
        for package_tool in $(package_route_tools); do
            command -v "$package_tool" >/dev/null 2>&1 || report_exit refusal missing-package-tool "$(solstone_msg 321 "$package_tool")"
        done
    fi

    if ! create_tmux_marker; then
        move_say "$(solstone_msg 366 "$HOME" "/.local/share/solstone-linux/desktop-capture-off")"
        MOVE_ROOT_CODE="move-not-started"
        MOVE_ROOT_MESSAGE="$(solstone_msg 363)"
        TMUX_MOVE_FRESH_DESKTOP=0
        case " $requested_components " in
            *" desktop "*) move_install_desktop ;;
            *) REPORT_COMPONENTS=$(remove_word "$REPORT_COMPONENTS" desktop) ;;
        esac
        return 0
    fi

    move_install_desktop

    rtm_err="${SCRATCH_DIR}/adopt.err"
    rtm_code=0
    "$MOVE_DESKTOP_BIN" terminal adopt-tmux --yes </dev/null >&2 2>"$rtm_err" || rtm_code=$?
    case "$rtm_code" in
        0)
            TMUX_MOVE_STATUS="moved"
            rtm_removed=0
            if (
                report_exit() { exit 1; }
                if [ "$TMUX_OLD_ROUTE" = "tree" ]; then
                    remove_moved_tree_tmux
                else
                    remove_moved_package_tmux
                fi
            ); then
                rtm_removed=1
            fi
            if [ "$rtm_removed" -eq 1 ]; then
                TMUX_MOVE_REASON="moved"
            else
                TMUX_MOVE_REASON="removal-failed"
                MOVE_ROOT_MESSAGE="$(solstone_msg 362)"
                rtm_line="curl -fsSL https://solstone.app/install.sh | sh -s -- --uninstall --components tmux --lane $(shell_quote "$OPT_LANE")"
                [ "$TMUX_OLD_ROUTE" != "tree" ] || rtm_line="${rtm_line} --prefix $(shell_quote "$TMUX_OLD_PREFIX")"
                move_say "$rtm_line"
            fi
            ;;
        75)
            TMUX_MOVE_REASON="retry"
            MOVE_ROOT_MESSAGE="$(solstone_msg 360)"
            ;;
        *)
            TMUX_MOVE_STATUS="failed"
            TMUX_MOVE_REASON="failed"
            MOVE_ROOT_MESSAGE="$(solstone_msg 359)"
            rtm_last=$(awk 'NF { line = $0 } END { print line }' "$rtm_err" 2>/dev/null || true)
            if [ -n "$rtm_last" ]; then
                move_say "$(solstone_msg 407 "$rtm_last")"
            else
                move_say "$(solstone_msg 408 "$rtm_code")"
            fi
            ;;
    esac
}

tmux_move_finish() {
    [ -n "$TMUX_OLD_ROUTE" ] || return 0
    refresh_receipt_headers
    [ "$TMUX_MOVE_ACTIVE" -eq 1 ] || return 0
    run_tmux_move
}

run_uninstall() {
    manifest_dir="${SCRATCH_DIR}/manifest"
    case "$DESKTOP_AUTO" in
        restore|detach-native|detach-both)
            detach_update_timer journal || report_exit refusal handler-failed "$(solstone_msg 354 "journal")"
            ;;
    esac
    for comp in $TREE_SELECTED_COMPONENTS; do
        uninstall_tree_component "$comp"
    done
    if [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        init_package_helper
        package_read_receipt
        for comp in $PACKAGE_SELECTED_COMPONENTS; do
            uninstall_package_component "$comp"
        done
    fi
    settle_empty_package_receipt
    if [ "$DESKTOP_AUTO" = restore ] && [ "$(cat "$pdu_choice" 2>/dev/null || true)" = on ]; then
        enable_desktop_updates
    fi
    report_exit "success" "uninstalled" "$(solstone_msg 351)"
}

package_reply_is_yes() {
    case "$1" in
        yes) return 0 ;;
    esac
    return 1
}

solstone_utf8_usable() {
    if command -v locale >/dev/null 2>&1; then
        _sol_charmap=$(locale charmap 2>/dev/null) || _sol_charmap=
        case "$_sol_charmap" in
            UTF-8) return 0 ;;
        esac
        if [ -n "$_sol_charmap" ]; then
            return 1
        fi
    fi
    if [ -n "${LC_ALL-}" ]; then
        _sol_locale_name=$LC_ALL
    elif [ -n "${LC_CTYPE-}" ]; then
        _sol_locale_name=$LC_CTYPE
    elif [ -n "${LANG-}" ]; then
        _sol_locale_name=$LANG
    else
        _sol_locale_name=
    fi
    case $_sol_locale_name in
        *UTF-8*|*utf8*) return 0 ;;
    esac
    return 1
}

solstone_have_terminal() {
    [ -t 2 ] && return 0
    sh -c 'test -t 0 </dev/tty' >/dev/null 2>&1
}

solstone_match_tag() {
    _sol_tag=$1
    while :; do
        case $_sol_tag in
            " "*) _sol_tag=${_sol_tag# } ;;
            "	"*) _sol_tag=${_sol_tag#	} ;;
            *) break ;;
        esac
    done
    while :; do
        case $_sol_tag in
            *" ") _sol_tag=${_sol_tag% } ;;
            *"	") _sol_tag=${_sol_tag%	} ;;
            *) break ;;
        esac
    done
    case $_sol_tag in
        ""|*[![:alnum:]_.@-]*) printf '%s\n' en-US; return ;;
    esac
    _sol_tag=${_sol_tag%%@*}
    _sol_tag=${_sol_tag%%.*}
    if [ -z "$_sol_tag" ]; then
        printf '%s\n' en-US
        return
    fi
    _sol_tag=$(printf '%s' "$_sol_tag" | tr '[:upper:]_' '[:lower:]-')
    case $_sol_tag in
        *[!a-z0-9-]*) printf '%s\n' en-US; return ;;
        en-us) printf '%s\n' en-US; return ;;
        es-419) printf '%s\n' es-419; return ;;
        zh-hans) printf '%s\n' zh-Hans; return ;;
        pt-br) printf '%s\n' pt-BR; return ;;
        de|it|te|th|hi|my|fr|id|ja|ko|mr|vi) printf '%s\n' "$_sol_tag"; return ;;
    esac
    _sol_lang=${_sol_tag%%-*}
    case $_sol_lang in
        [a-z][a-z]|[a-z][a-z][a-z]) ;;
        *) printf '%s\n' en-US; return ;;
    esac
    if [ "$_sol_lang" = und ]; then
        printf '%s\n' en-US
        return
    fi
    _sol_rest=${_sol_tag#*-}
    if [ "$_sol_rest" = "$_sol_tag" ]; then
        _sol_rest=
    fi
    _sol_script=
    _sol_region=
    _sol_bad=0
    while [ -n "$_sol_rest" ]; do
        case $_sol_rest in
            *-*)
                _sol_sub=${_sol_rest%%-*}
                _sol_rest=${_sol_rest#*-}
                ;;
            *)
                _sol_sub=$_sol_rest
                _sol_rest=
                ;;
        esac
        case $_sol_sub in
            [a-z][a-z][a-z][a-z])
                if [ -n "$_sol_script" ]; then _sol_bad=1; else _sol_script=$_sol_sub; fi
                ;;
            [a-z][a-z])
                if [ -n "$_sol_region" ]; then
                    _sol_bad=1
                else
                    _sol_region=$(printf '%s' "$_sol_sub" | tr '[:lower:]' '[:upper:]')
                fi
                ;;
            [0-9][0-9][0-9])
                if [ -n "$_sol_region" ]; then _sol_bad=1; else _sol_region=$_sol_sub; fi
                ;;
            *) _sol_bad=1 ;;
        esac
    done
    if [ "$_sol_bad" -ne 0 ]; then
        printf '%s\n' en-US
        return
    fi
    if [ -n "$_sol_script" ]; then
        _sol_max=$_sol_script
    elif [ "$_sol_lang" = zh ]; then
        case $_sol_region in
            AU|BN|GB|GF|HK|ID|MO|PA|PF|PH|PZ|SR|TH|TW|UK|US|VD|VN|036|096|158|254|258|344|360|446|591|608|704|740|764|826|840) _sol_max=hant ;;
            *) _sol_max=hans ;;
        esac
    else
        case $_sol_lang in
            de|fr|es|it|en|pt|id|in) _sol_max=latn ;;
            hi) _sol_max=deva ;;
            te) _sol_max=telu ;;
            th) _sol_max=thai ;;
            my) _sol_max=mymr ;;
            ja) _sol_max=jpan ;;
            ko) _sol_max=kore ;;
            mr) _sol_max=deva ;;
            vi) _sol_max=latn ;;
            *) printf '%s\n' en-US; return ;;
        esac
    fi
    if [ "$_sol_lang" = zh ]; then
        if [ "$_sol_max" = hans ]; then
            printf '%s\n' zh-Hans
        else
            printf '%s\n' en-US
        fi
        return
    fi
    if [ "$_sol_lang" = es ] && [ "$_sol_max" = latn ] && [ -n "$_sol_region" ]; then
        case $_sol_region in
            419|AR|BO|BR|BZ|CL|CO|CR|CU|DO|EC|GT|HN|JP|MX|NI|PA|PE|PR|PY|SV|US|UY|VE)
                printf '%s\n' es-419
                return
                ;;
        esac
    fi
    case $_sol_lang in
        de|it|fr)
            if [ "$_sol_max" = latn ]; then
                printf '%s\n' "$_sol_lang"
                return
            fi
            ;;
        te) if [ "$_sol_max" = telu ]; then printf '%s\n' te; return; fi ;;
        th) if [ "$_sol_max" = thai ]; then printf '%s\n' th; return; fi ;;
        hi) if [ "$_sol_max" = deva ]; then printf '%s\n' hi; return; fi ;;
        my) if [ "$_sol_max" = mymr ]; then printf '%s\n' my; return; fi ;;
        pt) if [ "$_sol_max" = latn ]; then printf '%s\n' pt-BR; return; fi ;;
        id|in) if [ "$_sol_max" = latn ]; then printf '%s\n' id; return; fi ;;
        ja) if [ "$_sol_max" = jpan ]; then printf '%s\n' ja; return; fi ;;
        ko) if [ "$_sol_max" = kore ]; then printf '%s\n' ko; return; fi ;;
        mr) if [ "$_sol_max" = deva ]; then printf '%s\n' mr; return; fi ;;
        vi) if [ "$_sol_max" = latn ]; then printf '%s\n' vi; return; fi ;;
    esac
    case $_sol_tag in
        es|es-es|es-latn|es-latn-es) printf '%s\n' es-419; return ;;
    esac
    if [ "$_sol_lang" = en ] && [ "$_sol_max" = latn ]; then
        printf '%s\n' en-US
        return
    fi
    printf '%s\n' en-US
}

solstone_human_tag() {
    if [ -n "$SOLSTONE_EXPLICIT_LANG" ]; then
        _sol_pick=$SOLSTONE_EXPLICIT_LANG
    elif [ -n "${LC_ALL:-}" ]; then
        _sol_pick=$LC_ALL
    elif [ -n "${LC_MESSAGES:-}" ]; then
        _sol_pick=$LC_MESSAGES
    else
        _sol_pick=${LANG:-}
    fi
    solstone_match_tag "$_sol_pick"
}

solstone_prepare_lang() {
    SOLSTONE_LANG=en-US
    SOLSTONE_HUMAN_LANG=en-US
    SOLSTONE_EXPLICIT_LANG=${SOLSTONE_INSTALL_LANG:-}
    unset SOLSTONE_INSTALL_LANG
    for _sol_arg in "$@"; do
        case $_sol_arg in
            --json|--non-interactive) return 0 ;;
        esac
    done
    solstone_utf8_usable || return 0
    solstone_have_terminal || return 0
    SOLSTONE_HUMAN_LANG=$(solstone_human_tag)
    if [ -t 2 ]; then
        SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG
    fi
}

# packed-reader-start
_sol_pack_fs=''
_sol_pack_us=''
_sol_pack_rs=''
_sol_pack_gs=''
_sol_pack_em=''
_sol_pack_leads=''
_sol_pack_codes='0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz!#%+,-./:;<=>@_~^'
_sol_pack_nl='
'
_sol_pack_load() {
    _sol_pack_blob=
    _sol_pack_sep=
    while IFS= read -r _sol_pack_line || [ -n "$_sol_pack_line" ]; do
        _sol_pack_blob="${_sol_pack_blob}${_sol_pack_sep}${_sol_pack_line}"
        _sol_pack_sep=$_sol_pack_nl
    done
}
_sol_pack_resolve() {
    _sol_pack_n=0
    _sol_pack_found=
    while IFS= read -r _sol_pack_name || [ -n "$_sol_pack_name" ]; do
        _sol_pack_n=$((_sol_pack_n + 1))
        if [ "$_sol_pack_name" = "$_sol_pack_id" ]; then
            _sol_pack_found=$_sol_pack_n
            break
        fi
    done <<'SOLSTONE_PACK_IDS'
installer-1-everything-available-journal-desktop
installer-1-everything-available-journal-desktop-tmux
installer-1-journal-app-and-solstone-app
installer-2-journal-app-only
installer-2-journal-only
installer-3-desktop-only
installer-3-solstone-app-only
installer-3-the-solstone-app-only-includes-terminal
installer-4-tmux-only
installer-a-home-directory-is-required-to-check
installer-a-journal-is-already-installed-for-help
installer-a-journal-is-already-installed-from-a
installer-a-journal-is-already-installed-from-a-2
installer-a-journal-is-already-installed-in
installer-a-journal-is-already-installed-in-to
installer-a-journal-package-is-installed-on-this
installer-after-setup-open-and-choose-pair-a
installer-after-setup-run-and-choose-pair-a
installer-after-setup-run-on-this-computer-open
installer-all-selected-components-installed-successfully
installer-an-empty-package-receipt-was-left-at
installer-an-existing-journal-installation-uses-the-low
installer-and-nothing-was-changed-to-fix-then
installer-another-platform-installation-holds-the-tree-lock
installer-appeared-during-installation-nothing-was-replaced
installer-architecture-is-not-supported-by-solstone-platform
installer-available-mac-components-journal-app-solstone-app
installer-bootstrap-contract-version-is-unsupported-requires-2
installer-bootstrap-revision-is-unsupported-requires-2
installer-cannot-be-combined-with-or
installer-cannot-contain-control-characters
installer-cannot-install-both-journal-and-cli-simultaneously
installer-choose-from-four-components-or-all
installer-choose-from-three-components-or-all
installer-choose-or
installer-component-is-claimed-by-both-tree-and
installer-component-is-not-installed-upgrade-installs-nothing
installer-component-is-package-owned
installer-component-is-tree-owned
installer-contains-unsupported-shell-or-path-syntax
installer-could-not-atomically-publish-current-pointer-for
installer-could-not-atomically-publish-public-pointer-for
installer-could-not-atomically-publish-the-tree-install
installer-could-not-create-a-protected-staging-directory
installer-could-not-create-component-destination
installer-could-not-create-public-binary-directory
installer-could-not-create-the-installer-workspace
installer-could-not-create-tree-receipt-directory
installer-could-not-detach-the-verified-disk-image
installer-could-not-discard-empty-tree-uninstall-receipt
installer-could-not-download-and-verify-minisign-check
installer-could-not-download-from
installer-could-not-extract-into-its-content-addressed
installer-could-not-extract-the-verified-archive
installer-could-not-install-in
installer-could-not-keep-a-copy-of-the
installer-could-not-make-executable
installer-could-not-make-the-install-handler-executable
installer-could-not-make-the-uninstall-handler-executable
installer-could-not-mount-the-downloaded-disk-image
installer-could-not-prepare-a-mount-point-for
installer-could-not-prepare-installer-runtime
installer-could-not-preserve-package-receipt-section
installer-could-not-preserve-package-receipt-section-for
installer-could-not-preserve-package-receipt-section-for-2
installer-could-not-preserve-the-receipt-section
installer-could-not-preserve-the-unchanged-receipt-section
installer-could-not-protect-the-installer-workspace
installer-could-not-publish-package-receipt
installer-could-not-publish-package-uninstall-receipt
installer-could-not-publish-refreshed-package-receipt
installer-could-not-publish-the-package-receipt-header
installer-could-not-publish-the-tree-receipt-header
installer-could-not-publish-tree-uninstall-receipt
installer-could-not-query-package
installer-could-not-query-package-identity-for
installer-could-not-read
installer-could-not-read-package-identity-for
installer-could-not-read-package-receipt
installer-could-not-read-the-files-the-package
installer-could-not-record-absent-pointer
installer-could-not-record-existing-path
installer-could-not-record-existing-pointer
installer-could-not-record-path-state
installer-could-not-record-the-pending-journal-install
installer-could-not-remove-completed-tree-receipt
installer-could-not-remove-incomplete-payload-at
installer-could-not-remove-journal-ownership-pointers
installer-could-not-remove-journal-payload-versions
installer-could-not-remove-package
installer-could-not-remove-the-current-pointer
installer-could-not-remove-the-journal-s-path
installer-could-not-remove-the-payload
installer-could-not-remove-the-public-pointer
installer-could-not-retain-package-receipt-state
installer-could-not-retain-package-receipt-state-2
installer-could-not-stage-current-pointer-for
installer-could-not-stage-handler-rollback-state
installer-could-not-stage-in
installer-could-not-stage-installer-runtime
installer-could-not-stage-package-component-receipt
installer-could-not-stage-package-receipt
installer-could-not-stage-package-receipt-read
installer-could-not-stage-pointer-rollback-state
installer-could-not-stage-public-pointer-for
installer-could-not-stage-refreshed-package-receipt
installer-could-not-stage-service-rollback-for
installer-could-not-stage-service-rollback-state
installer-could-not-stage-the-package-receipt-header
installer-could-not-stage-the-pending-journal-receipt
installer-could-not-stage-the-receipt-section
installer-could-not-stage-the-tree-install-receipt
installer-could-not-stage-the-tree-receipt-header
installer-could-not-stage-tree-uninstall-receipt
installer-could-not-verify-the-installed-files-against
installer-could-not-write-installer-runtime
installer-cryptographic-verification-failed-for
installer-curl-is-required-to-install-the-mac
installer-current-path-for-exists-but-is-not
installer-current-pointer-for-does-not-match-its
installer-desktop-artifact-digest-is-invalid
installer-desktop-artifact-member-is-missing
installer-desktop-artifacts-array-is-invalid
installer-desktop-automatic-failed
installer-desktop-automatic-on
installer-desktop-cargo-lock-digest-is-invalid
installer-desktop-native-artifact-does-not-match-the
installer-desktop-native-identity-does-not-match-the
installer-desktop-native-manifest
installer-desktop-native-manifest-contains-duplicate-selected-artifacts
installer-desktop-native-manifest-is-invalid
installer-desktop-native-manifest-is-missing
installer-desktop-native-manifest-is-missing-the-selected
installer-desktop-native-manifest-schema-version-is-unsupported
installer-desktop-native-signature
installer-desktop-recovery
installer-desktop-selected-filename-does-not-match-its
installer-desktop-selected-route-is-invalid
installer-desktop-solstone-desktop-role-desktop-version
installer-desktop-source-commit-is-invalid
installer-desktop-transfer-failed
installer-disk-image
installer-downgrade-refused
installer-download
installer-download-failed-for
installer-downloading
installer-dpkg-is-required-to-compare-debian-package
installer-dpkg-query-is-required-to-detect-package
installer-executable-for-does-not-match-its-receipt
installer-executable-for-is-not-owned
installer-executable-not-found-in-unpacked-tree
installer-expected-an-application-bundle-at
installer-failed-to-download
installer-fake-package-root-is-required-for-journal
installer-file-from-package-does-not-match-the-signed
installer-finish-setup
installer-finish-setup-2
installer-finish-setup-in-the-browser-that-just
installer-from-another-computer-forward-the-journal-s
installer-from-the-package-is-missing-or-is
installer-helper-failed-to-install-package
installer-http-scheme-is-only-permitted-for-loopback
installer-http-status-from
installer-http-status-while-downloading
installer-https-host-not-approved
installer-injected-failure-before-current-pointer-publication
installer-injected-tree-uninstall-interruption
installer-install-complete
installer-install-directory
installer-install-handler-failed-for
installer-install-handler-is-missing-for
installer-install-receipt-for-has-the-wrong-role
installer-install-receipt-for-is-malformed
installer-install-receipt-has-duplicate-ownership-for
installer-install-receipt-is-not-a-readable-regular
installer-installation-interrupted-no-existing-app-was-replaced
installer-installation-interrupted-preserve-installed-files-and-receipts
installer-installation-was-interrupted
installer-installed-files-exist-without-an-ownership-receipt
installer-installed-journal-package-is-owned-by-role
installer-installed-package-does-not-have-a-unique
installer-installed-package-does-not-match-intended-receipt
installer-installed-package-does-not-match-payload-receipt
installer-installed-package-has-an-invalid-receipt-phase
installer-installed-package-has-no-ownership-receipt
installer-installed-package-has-unexpected-architecture
installer-installed-package-identity-did-not-match-candidate
installer-installed-package-version-is-newer-than-candidate
installer-installed-state-for-has-no-platform-receipt
installer-installed-update-verifier-could-not-be-confirmed
installer-invalid-component-selection
installer-invalid-component-selection-to-skip-the-menu
installer-invalid-installer-origin
installer-invalid-loopback-origin
installer-invalid-platform-version
installer-invalid-release-lane
installer-is-already-installed-updates-stay-inside-the
installer-is-not-an-available-applications-directory
installer-is-not-one-of-the-choices
installer-is-not-writable-download-the-app-and
installer-it-is-needed-so-that-two-installs
installer-it-is-needed-to-check-each-download
installer-it-is-needed-to-unpack-each-download
installer-it-was-not-installed-from
installer-its-current-pointer-is-unreadable
installer-its-current-pointer-leaves-its-own-tree
installer-its-install-receipt-does-not-record-signature
installer-its-install-receipt-has-an-unsupported-schema
installer-its-install-receipt-has-no-single
installer-its-install-receipt-is-not-a-readable
installer-its-install-receipt-is-not-for-a
installer-its-install-receipt-is-too-large
installer-its-install-receipt-records-an-invalid-version
installer-its-install-receipt-records-an-unsupported-role
installer-its-install-receipt-records-no-release-lane
installer-its-journal-command-does-not-report-the
installer-its-journal-command-is-missing
installer-its-version-directory-or-current-pointer-is
installer-journal-checksum-sidecar
installer-journal-checksum-sidecar-does-not-match-the
installer-journal-checksum-sidecar-is-invalid
installer-journal-checksum-sidecar-is-missing-required-file
installer-journal-clean-uninstall-failed
installer-journal-command-does-not-match-its-owned
installer-journal-current-pointer-is-not-owned
installer-journal-current-pointer-is-unreadable
installer-journal-current-pointer-leaves-its-owned-tree
installer-journal-current-target-is-missing
installer-journal-install-receipt-does-not-match-installed
installer-journal-installation-did-not-finish-see-its
installer-journal-launcher-does-not-match-installed-state
installer-journal-launcher-version-does-not-match-its
installer-journal-minimum-bootstrap-revision-is-invalid
installer-journal-native-file-map-does-not-match
installer-journal-native-identity-does-not-match-the
installer-journal-native-manifest
installer-journal-native-manifest-is-invalid
installer-journal-native-manifest-is-missing
installer-journal-native-manifest-is-missing-required-file
installer-journal-native-signature
installer-journal-payload-contains-an-unsupported-symbolic-link
installer-journal-release-commit-is-invalid
installer-journal-release-field-does-not-match-the
installer-journal-release-identity-does-not-match-the
installer-journal-release-lock-digest-is-invalid
installer-journal-release-metadata
installer-journal-release-metadata-is-invalid
installer-journal-selected-filename-does-not-match-its
installer-journal-selected-route-is-invalid
installer-journal-setup-did-not-finish-see-its
installer-journal-solstone-journal-role-journal-cli-version
installer-latest-platform-version-is-invalid
installer-latest-version-response-is-malformed
installer-macos-did-not-accept-the-downloaded-app
installer-macos-did-not-accept-the-downloaded-disk
installer-macos-did-not-accept-the-installed-app
installer-macos-version-could-not-be-determined
installer-macos-version-is-not-supported
installer-manifest-catalogue-coordinate-does-not-match-the
installer-manifest-catalogue-revision-exceeds-maximum-digits
installer-manifest-catalogue-revision-is-invalid
installer-manifest-contains-duplicate-keys
installer-manifest-is-missing-required-field
installer-manifest-lane-does-not-match-the-requested
installer-manifest-lane-is-invalid
installer-manifest-minimum-installer-revision-is-invalid
installer-manifest-platform-key-id-does-not-match
installer-manifest-platform-key-id-is-invalid
installer-manifest-platform-version-does-not-match-the
installer-manifest-platform-version-is-invalid
installer-manifest-protocol-version-must-be-1
installer-manifest-rejected-by-rfc-8785-schema-whitelist
installer-manifest-requires-minimum-installer-revision-current-installer
installer-minisign-became-unavailable-during-verification-run-the
installer-move-solstone-for-tmux-into-the-solstone
installer-multi-hop-redirect-or-non-200-code
installer-native-authority-verifier-id-does-not-match
installer-native-authority-verifier-id-does-not-match-2
installer-needs-a-value
installer-needs-a-value-see
installer-needs-an-absolute-directory
installer-needs-which-was-not-found-nothing-was
installer-neither
installer-next-open-solstone-from-your-app-menu
installer-no-component-selection-was-made
installer-no-component-selection-was-made-to-skip
installer-no-installed-components-were-detected-for-upgrade
installer-nor
installer-nothing-in-your-journal-was-removed-the
installer-notice
installer-notice-was-installed-but-its-disk-image
installer-on-this-computer-the-solstone-app-won
installer-once-the-problem-above-is-fixed-run
installer-once-the-problem-above-is-fixed-run-2
installer-one-of-them-is-needed-to-download
installer-operating-system-is-not-supported-by-solstone
installer-or-open-solstone-from-your-app-menu
installer-origin-is-not-approved
installer-package-command-needs-approval-before-it-can
installer-package-command-plan-was-not-usable
installer-package-command-was-not-approved
installer-package-database-does-not-confirm-payload-receipt
installer-package-database-identity-for-does-not-match
installer-package-helper-failed-to-plan-package
installer-package-helper-ping-failed
installer-package-helper-script-not-found-at
installer-package-identity-for-is-malformed
installer-package-operations-need-sudo-access-run-then
installer-package-operations-need-sudo-install-it-or
installer-package-owned-journal-launcher-is-unavailable
installer-package-owned-launcher-is-unavailable
installer-package-query-returned-an-unsupported-state
installer-package-query-returned-malformed-absence
installer-package-query-returned-malformed-identity
installer-package-query-returned-malformed-output
installer-package-receipt-for-does-not-match-this
installer-package-receipt-for-is-malformed
installer-package-receipt-for-is-not-confirmed-by
installer-package-receipt-is-not-a-readable-regular
installer-package-remains-installed
installer-package-route-requires-install-it-or-use
installer-package-state-for-has-no-ownership-receipt
installer-package-state-for-needs-inspection-with
installer-payload-directory-for-is-not-owned
installer-platform-catalogue
installer-platform-signature
installer-preview-complete-no-changes-made
installer-preview-complete-no-changes-made-2
installer-production-installer-origin-must-be
installer-public-path-exists-but-is-not-a
installer-public-pointer-for-does-not-match-its
installer-recovery-is-incomplete-preserve-the-payload-and
installer-redirect-response-missing-location-header-from
installer-redirect-scheme-or-authority-change-forbidden
installer-replace-and-with-this-computer-s-login
installer-replace-and-with-this-computer-s-login-2
installer-response-exceeds-bytes
installer-rpm-is-required-to-detect-package-ownership
installer-run
installer-run-2
installer-run-the-installer-as-the-person-who
installer-run-the-same-command-again
installer-run-this-package-command-answer-or
installer-schema-1-manifest-must-not-contain-catalogue
installer-schema-2-manifest-missing-catalogue-revision
installer-schema-2-manifest-version-must-equal-components
installer-select-1-3-or-press-for-the
installer-select-components-by-number-1-3-or
installer-select-components-by-number-1-4-or
installer-selected-binary-is-unavailable-for-service-removal
installer-selected-components-uninstalled-successfully
installer-selected-mac-apps-installed-successfully-open-them
installer-service-operation-failed-see-diagnostics-above
installer-service-removal-failed-for
installer-service-setup-start-was-skipped
installer-sha256-mismatch-for-expected-got
installer-solstone-for-linux
installer-solstone-for-mac
installer-solstone-for-tmux-move-failed-old-install-kept
installer-solstone-for-tmux-move-will-retry-later
installer-solstone-for-tmux-was-kept-move-declined
installer-solstone-for-tmux-was-moved-old-install-kept
installer-solstone-for-tmux-was-not-moved-a
installer-solstone-for-tmux-was-not-moved-into
installer-solstone-for-tmux-was-not-moved-into-2
installer-solstone-for-tmux-was-not-moved-into-3
installer-solstone-on-macos-requires-apple-silicon
installer-solstone-platform-catalogue
installer-solstone-requires-macos-15-or-later
installer-sudo-authentication-failed
installer-terminal-is-part-of-the-solstone-app
installer-test-seam-forced-package-global-refresh-failure
installer-that-option-applies-only-to-linux-installs
installer-the-browser-could-not-open-open-the
installer-the-browser-could-not-open-run-the
installer-the-desktop-app-isn-t-available-for-4
installer-the-downloaded-app-has-an-invalid-code-signature
installer-the-downloaded-app-has-the-wrong-bundle-identifier
installer-the-downloaded-app-has-the-wrong-signing-team
installer-the-downloaded-app-signing-identity-could-not-be-read
installer-the-downloaded-disk-image-has-an-invalid
installer-the-files-the-package-installed-are-not
installer-the-installed-app-has-an-invalid-code-signature
installer-the-installed-app-has-the-wrong-bundle-identifier
installer-the-installed-app-has-the-wrong-signing-team
installer-the-installed-app-signing-identity-could-not-be-read
installer-the-journal-in-could-not-be-identified
installer-the-journal-in-follows-the-lane-to
installer-the-journal-in-is-installed-as-to
installer-the-journal-in-was-installed-by-the
installer-the-journal-installed-and-is-ready-to
installer-the-journal-installer-did-not-verify-the
installer-the-journal-is-installed-but-its-model
installer-the-journal-was-not-installed-so-the
installer-the-mac-app-installer-does-not-remove
installer-the-mac-app-installer-uses-the-current
installer-the-mac-apps-update-themselves-open-each
installer-the-mac-download-redirect-is-malformed
installer-the-mac-download-redirected-outside-its-approved
installer-the-package-database-lists-something-other-than
installer-the-package-does-not-match-the-signed
installer-the-package-on-this-computer-is-for
installer-the-package-on-this-computer-is-newer
installer-the-package-on-this-computer-is-not
installer-the-package-on-this-computer-now-updates
installer-the-solstone-app-can-t-start-on
installer-the-solstone-app-could-not-take-over
installer-the-solstone-app-could-not-take-over-2
installer-the-version-it-selects-does-not-match
installer-the-version-it-selects-does-not-match-2
installer-the-version-it-selects-has-an-invalid
installer-the-version-it-selects-has-no-record
installer-the-version-it-selects-is-not-a
installer-then-open-solstone-from-your-app-menu
installer-then-run-on-this-computer-and-open
installer-this-computer-has-a-second-journal-installation
installer-this-installer-could-not-put-back-its
installer-this-installer-did-not-take-it-over
installer-this-installer-did-not-take-over-your
installer-this-installs-the-solstone-app-moves-solstone
installer-this-moves-solstone-for-tmux-into-the
installer-this-release-cannot-verify-the-installed-journal
installer-this-release-has-no-file-inventory-for
installer-this-release-s-file-inventory-for-the
installer-tmux-artifact-digest-is-invalid
installer-tmux-artifact-member-is-missing
installer-tmux-artifacts-array-is-invalid
installer-tmux-checksum-manifest
installer-tmux-checksum-manifest-is-invalid
installer-tmux-checksum-manifest-is-missing
installer-tmux-checksum-signature
installer-tmux-executable-digest-is-invalid
installer-tmux-executable-identity-does-not-match-the
installer-tmux-native-identity-does-not-match-the
installer-tmux-selected-artifact-digest-does-not-match
installer-tmux-selected-filename-does-not-match-its
installer-tmux-selected-route-is-invalid
installer-tmux-solstone-tmux-integration-role-tmux-version
installer-tmux-source-commit-is-invalid
installer-tmux-target-artifact-does-not-match-the
installer-tmux-target-manifest
installer-tmux-target-manifest-contains-duplicate-selected-artifacts
installer-tmux-target-manifest-digest-does-not-match
installer-tmux-target-manifest-is-invalid
installer-tmux-target-manifest-is-missing
installer-tmux-target-manifest-is-missing-the-selected
installer-tmux-target-schema-version-is-unsupported
installer-to-add-the-solstone-app-on-this
installer-to-finish-setup-open-your-journal-s
installer-to-get-updates-through-your-system-s
installer-tree-receipt-directory-is-not-writable
installer-tree-receipt-for-contains-an-unsafe-executable
installer-tree-receipt-for-contains-an-unsafe-target
installer-tree-receipt-for-does-not-match-installed
installer-tree-receipt-for-has-invalid-service-policy
installer-tree-receipt-for-is-incomplete
installer-tree-receipt-for-is-missing-service-policy
installer-tree-receipt-for-leaves-its-owned-paths
installer-tree-receipt-path-is-not-a-readable
installer-tree-receipt-path-is-not-a-regular
installer-tree-state-for-changed-before-installation
installer-tree-state-for-has-no-ownership-receipt
installer-tree-state-for-is-incomplete
installer-unconfigured-package-does-not-match-the-pending
installer-unconfigured-package-has-no-matching-pending-installation
installer-uninstall-complete
installer-uninstall-handler-failed-for
installer-uninstall-handler-is-missing-for
installer-unknown-argument
installer-unknown-route
installer-unrecognized-component
installer-unrecognized-mac-component
installer-unsupported-architecture-for-desktop
installer-unsupported-architecture-for-tmux
installer-unsupported-schema-version
installer-unsupported-url-scheme
installer-upgrade-complete
installer-url-contains-forbidden-fragment
installer-url-contains-forbidden-userinfo
installer-use-the-apps-in-this-shell
installer-variant-for-on-is-missing-in-manifest
installer-verify-the-journal-installation-before-removing-it
installer-was-found
installer-was-not-found
installer-was-not-moved-into-place
installer-without-this-installer-s-record-so-this
installer-your-journal-and-the-solstone-app-update
installer-your-journal-now-updates-with-this-installer
installer-your-journal-updates-itself-once-a-day
installer-your-journal-was-updated-where-it-is
installer-your-package-manager
SOLSTONE_PACK_IDS
    if [ -n "$_sol_pack_found" ]; then
        _sol_pack_id=$_sol_pack_found
    else
        _sol_pack_id=
    fi
}
_sol_pack_select() {
    _sol_pack_left=$_sol_pack_id
    _sol_pack_tail=$_sol_pack_blob
    while [ "$_sol_pack_left" -gt 0 ]; do
        case "$_sol_pack_tail" in
            *"$_sol_pack_fs"*)
                _sol_pack_tail=${_sol_pack_tail#*"$_sol_pack_fs"}
                ;;
            *)
                _sol_pack_tail=
                break
                ;;
        esac
        _sol_pack_left=$((_sol_pack_left - 1))
    done
    case "$_sol_pack_tail" in
        *"$_sol_pack_fs"*)
            _sol_pack_rec=${_sol_pack_tail%%"$_sol_pack_fs"*}
            ;;
        *)
            _sol_pack_rec=$_sol_pack_tail
            ;;
    esac
}
_sol_pack_spell() {
    _sol_pack_words=${_sol_pack_blob%%"$_sol_pack_fs"*}
    [ -n "$_sol_pack_words" ] || return 0
    _sol_pack_tail=$_sol_pack_rec
    _sol_pack_rec=
    while :; do
        _sol_pack_head=${_sol_pack_tail%%["$_sol_pack_leads"]*}
        _sol_pack_rec=$_sol_pack_rec$_sol_pack_head
        _sol_pack_tail=${_sol_pack_tail#"$_sol_pack_head"}
        [ -n "$_sol_pack_tail" ] || return 0
        _sol_pack_after=${_sol_pack_tail#??}
        _sol_pack_code=${_sol_pack_tail%"$_sol_pack_after"}
        _sol_pack_skip=${_sol_pack_leads%%"${_sol_pack_code%?}"*}
        _sol_pack_left=${#_sol_pack_skip}
        _sol_pack_word=$_sol_pack_words
        while [ "$_sol_pack_left" -gt 0 ]; do
            _sol_pack_word=${_sol_pack_word#*"$_sol_pack_em"}
            _sol_pack_left=$((_sol_pack_left - 1))
        done
        _sol_pack_word=${_sol_pack_word%%"$_sol_pack_em"*}
        _sol_pack_skip=${_sol_pack_codes%%"${_sol_pack_code#?}"*}
        _sol_pack_left=${#_sol_pack_skip}
        while [ "$_sol_pack_left" -gt 0 ]; do
            _sol_pack_word=${_sol_pack_word#*"$_sol_pack_gs"}
            _sol_pack_left=$((_sol_pack_left - 1))
        done
        _sol_pack_tail=${_sol_pack_word%%"$_sol_pack_gs"*}$_sol_pack_after
    done
}
_sol_load_en_US() {
    _sol_pack_load <<'SOLSTONE_PACK_en_US'
  1) everything available (journal, desktop)
  1) everything available (journal, desktop, tmux)
  1) journal app and solstone app
  2) journal app only
  2) journal only
  3) desktop only
  3) solstone app only
  3) the solstone app only (includes terminal, with or without a desktop)
  4) tmux only
a home directory is required to run the installerA journal is already installed 1 For help, see 2A journal is already installed from a 1 or 2 package 3 To remove it with this installer, run this installer with 4 first, which records it, then remove it.A journal is already installed from a 1 or 2 package 3 To update it with this installer, run it with 4 instead.A journal is already installed in 1 2A journal is already installed in 1 2 To finish or update that journal, run: 3a journal package is installed on this computer tooafter setup, open 12 and choose pair a device to make its pairing link.after setup, run 1 2 and choose pair a device to make its pairing link.after setup, run 1 2 on this computer, open the link on the other computer within a minute, and choose pair a device to make its pairing link.All selected components installed successfullyan empty package receipt was left at 1
an existing journal installation uses the low-level journal bootstrap; update it with 1 21 2, and 3. Nothing was changed. To fix: 4, then run the installer again.Another platform installation holds the tree lock at 11 appeared during installation; nothing was replacedArchitecture 1 is not supported by Solstone platformAvailable mac components: journal app, solstone appBootstrap contract version 1 is unsupported (requires >= 2)Bootstrap revision 1 is unsupported (requires >= 2)1 cannot be combined with 2 or 31 cannot contain control charactersCannot install both journal and cli simultaneously (source ambiguous)choose what to install with 1 2, 3, 4, 5, or 6. for example: 7choose what to install with 1 2, 3, 4, or 5. for example: 6choose 1 or 2Component 1 is claimed by both tree and package routesComponent 1 is not installed; upgrade installs nothing newComponent 1 is package-ownedComponent 1 is tree-owned1 contains unsupported shell or path syntaxCould not atomically publish current pointer for 1Could not atomically publish public pointer for 1Could not atomically publish the tree install receiptCould not create a protected staging directory in 1Could not create component destination 1Could not create public binary directory 1Could not create the installer workspaceCould not create tree receipt directory 1Could not detach the verified 1 disk imageCould not discard empty tree uninstall receiptCould not download and verify 1. Check your connection or 2, then retry.could not download from 1; check any error above and try againCould not extract 1 into its content-addressed destinationCould not extract the verified 1 archive.Could not install 1 in 2Could not keep a copy of the install receipt before taking over the journal. Nothing was changed.Could not make 1 executableCould not make the 1 install handler executableCould not make the 1 uninstall handler executableCould not mount the downloaded 1 disk imageCould not prepare a mount point for 1could not prepare installer runtimeCould not preserve package receipt sectioncould not preserve package receipt section for 1Could not preserve package receipt section for 1Could not preserve the 1 receipt sectionCould not preserve the unchanged 1 receipt sectionCould not protect the installer workspaceCould not publish package receiptCould not publish package uninstall receiptcould not publish refreshed package receiptCould not publish the package receipt headerCould not publish the tree receipt headerCould not publish tree uninstall receiptCould not query package 1Could not query package identity for 1Could not read 1Could not read package identity for 1Could not read package receiptCould not read the files the 1 package installed.Could not record absent pointer 1Could not record existing path 1Could not record existing pointer 1could not record 1 stateCould not record the pending journal installCould not remove completed tree receipt1; could not remove incomplete payload at 2Could not remove journal ownership pointersCould not remove journal payload versionscould not remove package 1; check any output aboveCould not remove the 1 current pointerCould not remove the journal's 1 lines from your shell startup filesCould not remove the 1 payloadCould not remove the 1 public pointerCould not retain package receipt statecould not retain package receipt stateCould not stage current pointer for 1could not stage handler rollback stateCould not stage 1 in 2could not stage installer runtimeCould not stage package component receiptCould not stage package receiptCould not stage package receipt readCould not stage pointer rollback stateCould not stage public pointer for 1could not stage refreshed package receiptcould not stage service rollback for 1could not stage service rollback stateCould not stage the package receipt headerCould not stage the pending journal receiptCould not stage the 1 receipt sectionCould not stage the tree install receiptCould not stage the tree receipt headerCould not stage tree uninstall receiptCould not verify the installed 1 files against the signed release. Install a newer release.could not write installer runtimeCryptographic verification failed for 11 is required to install the mac appsCurrent path for 1 exists but is not a platform-managed symlinkCurrent pointer for 1 does not match its receiptDesktop artifact digest is invalidDesktop artifact member is missing 1Desktop artifacts array is invalidthe installer couldn't confirm that daily updates are on. to turn them on, run 1the solstone app checks for updates once a day and installs them in the background. to turn this off, run 1Desktop Cargo.lock digest is invalidDesktop native artifact does not match the selected platform entryDesktop native identity does not match the selected platform entrydesktop native manifestDesktop native manifest contains duplicate selected artifactsDesktop native manifest is invalid (1)Desktop native manifest is missing 1Desktop native manifest is missing the selected artifactDesktop native manifest 1 is unsupporteddesktop native signaturethe installer couldn't confirm the last installed version of the app. to reinstall the app first, use 1. if that fails, visit support.solstone.app.Desktop selected filename does not match its producer routeDesktop selected route is invalid  - desktop: Solstone Desktop (role: desktop, version: 1)
Desktop source commit is invalidthe installer couldn't confirm that daily updates are on. run the same install command again to retry.1 disk imagesolstone only updates forward (1 is older than 2). nothing was changed. if you passed 3, run the installer again without it to install the latest release.downloaddownload of 1 failed; check any error above and try againdownloading 11 is required to compare Debian package versions1 is required to detect package ownershipExecutable for 1 does not match its receiptExecutable for 1 is not ownedExecutable 1 not found in unpacked treeExpected an application bundle at 1Failed to download 1Fake package root is required for journal setup1 from the 2 package does not match the signed release.finish setup: 1 2finish setup: 12finish setup in the browser that just opened. if you close it, run: 1 2from another computer, forward the journal's ports over 1:1 from the 2 package is missing or is not a regular file.could not install package 1; check any output above1 scheme is only permitted for loopback hosts: 21 status 2 from 31 status 2 while downloading 31 host not approved: 2Injected failure before current pointer publicationInjected tree uninstall interruptioninstall complete.install directory: 1Install handler failed for 1Install handler is missing for 1Install receipt for 1 has the wrong roleInstall receipt for 1 is malformedInstall receipt has duplicate ownership for 1Install receipt is not a readable regular fileinstallation interrupted; no existing app was replacedinstallation interrupted; preserve installed files and receipts before retryinginstallation was interruptedInstalled files exist without an ownership receiptInstalled journal package is owned by role 1Installed package 1 does not have a unique package receiptInstalled package 1 does not match intended receiptInstalled package 1 does not match payload receiptInstalled package 1 has an invalid receipt phaseInstalled package 1 has no ownership receiptInstalled package 1 has unexpected architecture 2Installed package identity did not match candidate 1Installed package 1 version 2 is newer than candidate 3installed state for 1 has no platform receipt; preserve the installed files; platform ownership cannot be establishedthe installed 1 update verifier could not be confirmed for this updateInvalid component selection '1'Invalid component selection '1' (to skip the menu, run: 2; choices: 3)Invalid installer origin: 1Invalid loopback origin: 1Invalid platform version: 1Invalid release lane: 11 is already installed; updates stay inside the app.1 is not an available applications directory'1' is not one of the choices.
1 is not writable; download the app and move it there with 2it is needed so that two installs cannot run at onceit is needed to check each downloadit is needed to unpack each downloadit was not installed from 1its current pointer is unreadableits current pointer leaves its own treeits install receipt does not record signature verificationits install receipt has an unsupported schemaits install receipt has no single 1its install receipt is not a readable fileits install receipt is not for a tree installits install receipt is too largeits install receipt records an invalid versionits install receipt records an unsupported role or setup stateits install receipt records no release laneits journal command does not report the version in its install receiptits journal command is missingits version directory or current pointer is missingjournal checksum sidecarJournal checksum sidecar does not match the selected platform entryJournal checksum sidecar is invalid (1)Journal checksum sidecar is missing required file 1journal clean uninstall failedjournal command does not match its owned treejournal current pointer is not ownedjournal current pointer is unreadablejournal current pointer leaves its owned treejournal current target is missingjournal install receipt does not match installed statejournal installation did not finish; see its output abovejournal launcher does not match installed statejournal launcher version does not match its receiptJournal minimum bootstrap revision is invalidJournal native file map does not match the selected platform entryJournal native identity does not match the selected platform entryjournal native manifestJournal native manifest is invalid (1)Journal native manifest is missing 1Journal native manifest is missing required file 1journal native signaturejournal payload contains an unsupported symbolic linkJournal release commit is invalidJournal release field 1 does not match the selected platform entryJournal release identity does not match the selected platform entryJournal release lock digest is invalidjournal release metadataJournal release metadata is invalid (1)Journal selected filename does not match its producer routeJournal selected route is invalidJournal setup did not finish; see its output above. Once the problem is fixed, run the same 1 command again. If model installation did not finish, run 2 3 first.  - journal: Solstone Journal (role: journal/cli, version: 1)
Latest platform version is invalidLatest version response is malformedmacos did not accept the downloaded 1macos did not accept the downloaded 1 disk imagemacos did not accept the installed 1macos version could not be determinedmacos version 1 is not supportedmanifest catalogue coordinate does not match the requested coordinatemanifest 1 exceeds maximum digitsmanifest 1 is invalidManifest contains duplicate keys (1)Manifest is missing required field 1Manifest lane does not match the requested laneManifest lane is invalidManifest minimum installer revision is invalidManifest platform key ID does not match the embedded pinManifest platform key ID is invalidmanifest platform version does not match the requested coordinatemanifest platform version is invalidmanifest protocol version must be 1Manifest rejected by RFC 8785 schema whitelist parser (1)Manifest requires minimum installer revision 1 (current installer is revision 2)1 became unavailable during verification. Run the installer again.move solstone for tmux into the solstone app? answer 1 or 2: Multi-hop redirect or non-200 code (1) from 2Native authority 1 '2' does not match expected pin '3:4' for component desktopNative authority 1 '2' does not match expected pin '3' for component 41 needs a value1 needs a value; see 21 needs an absolute directory1 2 needs 3, which was not found. Nothing was changed. To fix: leave out 4, and the installer uses its default tree route.Neithernext: open solstone from your app menu. its journal tab finds a journal on this computer, or takes a pairing link from one on another computer.No component selection was madeNo component selection was made (to skip the menu, run: 1; choices: 2)No installed components were detected for upgrade1 2 nor 31. Nothing in your journal was removed. 2 the same 3 command again, and it will finish installing the journal.Notice: 1Notice: 1 was installed, but its disk image remains mounted.on this computer the solstone app won't take in your screen, audio or desktop activity until you turn them on in the app.Once the problem above is fixed, runonce the problem above is fixed, runone of them is needed to download solstoneOperating system 1 is not supported by Solstoneor open solstone from your app menu: its journal tab finds your journal, and one press connects.Origin is not approved: 1package command needs approval before it can runpackage command plan was not usablepackage command was not approvedPackage database does not confirm payload receipt for 1Package database identity for 1 does not match its receiptPackage helper failed to plan package 1Package helper PING failedPackage helper script not found at 1Package identity for 1 is malformedpackage operations need 1 access; run 2, then retry, or use the tree routepackage operations need 1; install it or use the tree routePackage-owned journal launcher is unavailablepackage-owned launcher 1 is unavailablePackage query returned an unsupported statePackage query returned malformed absencePackage query returned malformed identityPackage query returned malformed outputPackage receipt for 1 does not match this host routePackage receipt for 1 is malformedPackage receipt for 1 is not confirmed by the package databasePackage receipt is not a readable regular filePackage 1 remains installedpackage route requires 1; install it or use the tree routePackage state for 1 has no ownership receiptpackage state for 1 needs inspection with 2Payload directory for 1 is not ownedplatform catalogueplatform signaturepreview complete; no changes made.preview complete; no changes madeProduction installer origin must be 1Public path 1 exists but is not a platform-managed symlinkPublic pointer for 1 does not match its receipt1; recovery is incomplete; preserve the payload and receipts for inspectionRedirect response missing Location header from 1Redirect scheme or authority change forbiddenreplace 1 and 2 with this computer's 3 login and address, and keep that terminal open. the second port lets an agent on this computer finish connecting from your other computer's browser.replace 1 and 2 with this computer's 3 login and address. keep that terminal open, then open 45 on the other computer. the second port lets an agent on this computer finish connecting from that browser.1 response exceeds 2 bytes1 is required to detect package ownershipRunrunrun the installer as the person who will use solstone, or pass 1 and set up services as that personrun the same 1 command again.run this package command? answer 1 or 2schema 1 manifest must not contain 1schema 2 manifest missing 1schema 2 manifest version must equal components.journal.versionSelect 1-3, or press 1 for the journal app only: Select components by number (1-3), or press 1 for the journal only: Select components by number (1-4), or press 1 for the journal only: selected binary is unavailable for 1 service removalSelected components uninstalled successfullySelected mac apps installed successfully. Open them to finish setup and receive updates.1 service operation failed; see diagnostics aboveService removal failed for 1service setup/start was skipped (1).1 mismatch for 2 (expected 3, got 4)
solstone for linux:

solstone for mac:
solstone for tmux could not be moved into the solstone app; it was left in placesolstone for tmux has not been moved yet; run the upgrade again latersolstone for tmux was kept; the move was not approvedsolstone for tmux was moved into the solstone app, but the old install could not be removedsolstone for tmux was not moved: a setting it needs could not be savedsolstone for tmux was not moved into the solstone app. to move it, run this installer as yourself, not as root.solstone for tmux was not moved into the solstone app: the move is not available on this computer yet.solstone for tmux was not moved into the solstone app: could not create 12solstone on macos requires Apple SiliconSolstone Platform Catalogue:
solstone requires macos 15 or later1 authentication failedterminal is part of the solstone app; choose desktoptest seam forced package global refresh failureThat option applies only to linux installsthe browser could not open. open the setup link above.the browser could not open. run the command above.the desktop app isn't available for 1the downloaded 1 has an invalid code signaturethe downloaded 1 has the wrong bundle identifierthe downloaded 1 has the wrong signing teamthe downloaded 1 signing identity could not be readThe downloaded 1 disk image has an invalid signatureThe files the 1 package installed are not the files of the signed release.the installed 1 has an invalid code signaturethe installed 1 has the wrong bundle identifierthe installed 1 has the wrong signing teamthe installed 1 signing identity could not be readthe journal in 1 could not be identified, so this installer did not take it over: 2. Nothing was changed. For help, see 3the journal in 1 follows the 2 lane. To keep it there, run the same command again with 3 4. Nothing was changed.the journal in 1 is installed as 2. To update it, run the same command again with 3 4. Nothing was changed.the journal in 1 was installed by the journal's own installer. To remove it with this installer, run this installer with 2 first, which takes the journal over where it is, then remove it. Nothing was changed.1; the journal installed and is ready to use, but this installer could not record that it did. Once the problem above is fixed, run the same 2 command again to record it.The Journal installer did not verify the existing files.The journal is installed, but its model installation did not finish. Nothing in your journal was removed. To finish it, run: 1 2, then 31. The journal was not installed, so 2 the same 3 command again.The mac app installer does not remove appsThe mac app installer uses the current release channelThe mac apps update themselves; open each app to update itThe mac download redirect is malformedThe mac download redirected outside its approved release channelThe package database lists something other than a file for the 1 package: 2.1the 2 package does not match the signed release.The 1 package on this computer is for 2, and this release is for 3.The 1 package on this computer, 2, is newer than this release.The 1 package on this computer is not fully installed. Check it with 2 first.the 1 package on this computer now updates with this installer.the solstone app can't start on this computer yet, because it needs libraries that aren't installed1. install them with 2 and then run the same command again.the solstone app could not take over solstone for tmux: 1the solstone app could not take over solstone for tmux (exit 1)the version it selects does not match its install receiptthe version it selects does not match its release recordthe version it selects has an invalid digest recordthe version it selects has no 1 recordthe version it selects is not a real directorythen open solstone from your app menu: its journal tab finds your journal, and one press connects.then run 1 2 on this computer to print a link. open that link on the other computer within a minute.this computer has a second journal installation in 1, from the journal's own installer, so this installer will not change either one. Nothing was changed. For help, see 21; this installer could not put back its install receipt at 21 This installer did not take it over. Nothing was changed.1. This installer did not take over your journal, and it works as it did before, in 2. 3 the same 4 command to try again.this installs the solstone app, moves solstone for tmux into it, and removes solstone for tmux. what it still has waiting goes into your journal through the solstone app, and anything that can't go stays on this computer.this moves solstone for tmux into the solstone app, and removes solstone for tmux. what it still has waiting goes into your journal through the solstone app, and anything that can't go stays on this computer. if the solstone app isn't paired yet, it pairs with the journal solstone for tmux uses.This release cannot verify the installed journal program. To verify the current installation, use the journal installer from 1 with the installed prefix, role, and journal version from its install receipt.This release has no file inventory for the 1 package.This release's file inventory for the 1 package is not usable.Tmux artifact digest is invalidTmux artifact member is missing 1Tmux artifacts array is invalidtmux checksum manifestTmux checksum manifest is invalid (1)Tmux checksum manifest is missing 1tmux checksum signatureTmux executable digest is invalidTmux executable identity does not match the selected platform entryTmux native identity does not match the selected platform entryTmux selected artifact digest does not match signed checksumsTmux selected filename does not match its producer routeTmux selected route is invalid  - tmux: Solstone Tmux Integration (role: tmux, version: 1)
Tmux source commit is invalidTmux target artifact does not match the selected platform entrytmux target manifestTmux target manifest contains duplicate selected artifactsTmux target manifest digest does not match signed checksumsTmux target manifest is invalid (1)Tmux target manifest is missing 1Tmux target manifest is missing the selected artifactTmux target 1 is unsupportedto add the solstone app on this computer, run:to finish setup, open your journal's address with 1 at the end, usually 2.to get updates through your system's updater, add the solstone repository: 1Tree receipt directory 1 is not writableTree receipt for 1 contains an unsafe executable pathTree receipt for 1 contains an unsafe targetTree receipt for 1 does not match installed statetree receipt for 1 has invalid service policyTree receipt for 1 is incompletetree receipt for 1 is missing service policyTree receipt for 1 leaves its owned pathsTree receipt path is not a readable regular fileTree receipt path 1 is not a regular fileTree state for 1 changed before installationTree state for 1 has no ownership receiptTree state for 1 is incompleteunconfigured package 1 does not match the pending installationunconfigured package 1 has no matching pending installation; inspect 2uninstall complete.Uninstall handler failed for 1Uninstall handler is missing for 1Unknown argument: 1Unknown route: 1Unrecognized component: 1Unrecognized mac component: 1Unsupported architecture for Desktop: 1Unsupported architecture for Tmux: 1unsupported 1: 2Unsupported URL scheme: 1upgrade complete.URL contains forbidden fragment: 1URL contains forbidden userinfo: 1to use the apps in this shell: 1Variant 1 for 2 on 3 is missing in manifestVerify the Journal installation before removing it.was foundwas not found1 was not moved into placewithout this installer's record, so this installer will not change it. Nothing was changed.your journal and the solstone app update themselves: once a day they check for a new version and install it in the background. your journal never restarts on its own; the new version starts the next time it does. to turn this off: 1your journal now updates with this installer, from where it is: 1your journal updates itself: once a day it checks for a new version and installs it in the background. the new version starts the next time your journal does. to turn this off: 11. Your journal was updated where it is, in 2, but this installer did not take it over. Once the problem above is fixed, run the same 3 command again.your package manager
SOLSTONE_PACK_en_US
}
_sol_load_es_419() {
    _sol_pack_load <<'SOLSTONE_PACK_es_419'
de el la El 1ar o 0no e se que za d1Qe un 2Lpen Cu7Lpes  0N al conó La ci1q estos 2ra 0a 2yQ51su 08521 las 4o CadalTC,ta entdesSalizuna lo do 2R1apptu Mo 3proqQl@orpor l0recibma Moperke : 4árbol lQ8istry9FTYyd%6enlace ado 79a 1SR7BGVreTere comtmuxT0Ler @or 6 s 0fe C29cambio/4v8.g.te B7G1VbpaquetSuactuquife %fadVblelicnativiniciyp5o to que,E+4otraB0W.ada Z:tuabre Yb;-gAl as N,%o 1FVcEAa6gSionQlaparvermancion7Jtiene sU%ble 3o _Xg+caQOn5T2O3KTttendSinh>le9@oO1x, da sin 2Xsta es-Sa , -o 6o L1v 7o+4a@UGaHX9pudiaritorisKa 6cargminter6zfaljShmVadf827o 9NQetT04árbolmaincor4tointD8Rj(e)a 86c+E81e; B4revisarribaa, S^ke. Jal, existepa. ca arlaa a e. si B1s fir+hslafirWNMle U4kj3hashEantME0Pimajdisco ón No adorrecponpre7 regdi4tYrujdadco#pSe . 74pia artefacPara hacsolo J0Zafirm67lXV:Q0serviciluego jMectO2mac ra 071AvezSXactivG28Z,nelige canMese+o-aén 02a EenNtrCe3:, q@TGZy UH7,, ITYbX9S;5y5B7J, IcfoIk2coHpr 1O02coH@Vl: mY9ma UA-a anSiorYa Rub3n8+válipk#ifiSválidarchivSáescriNRtaciónfiguUBidentiNA36CCV<7i/ZXakarOD-advincu7LePFgjhay E. FG=+iindiNservRónDaWLPBKe UBf.) Lotrhmacos a Ginstála1#CA9yQ2a 2didaSad6NWarece 8q8f, j8T3/. BG4F<3i. xGqFuDqy 2W!_Qrol Q6fallXnrwpi3y^!CY<6@DZgX%flle U1Falj0QesprMTSLres5deja smatAwzo +a 0;rsigue FcreYnaveg3lanz3 código nXreemplazlktop3j8todavhv9corrij1wXWsinsta!siejec7coincielec!ifi65vuelve a WrDraQRAkrWpletmismo 7pudis5iNsulía eron genK6Z, 8FpubYDb%J;WJdDC/2garranTAanp0hioARamás salida #ej_hKlonuevo BinméC0XCDNO8R, o 2msistK8LEzKsfor+fu6servWkJD0revisi1^9I ~50QJmenúmero adRistraprobbsecQCsegunpncreguvalorsuWGsumaCGURL áloste o 4aro07a B1i1dDrerCqué 7,1VCM62F14puer5A85zM8h, s3u%Tko . CuRonLqleGeLRca9XdFTLlcampFexAU: qsE: xorigG%MF2Z%og. P5Tjgw_4Ho6vi,: _=Ho-^h3U0escribiOUUO.L; 0whibicR~MKcaB-U1<^abri!Zcukus1=in2WFFG=GHEkIt62ó. EI  - 3b4tfQjalshelj<  1) 1/N0momo! ly Qdl7opin I1  3cmy fXFall4dupYTo VdktaT6u3PEy.Qqop%esagP Zbz;fdviOYpriBario Va 1Z-deterRauNC>8~, 7BC_QDadoGl5qH_0Va 1uG8NocidH3VXF2EPQ:u3d:aCfic_oZdebe s9IdMrespuSVr.journalpendi.v9w50JCom5Elige apunjphostmíni+púbYa@.inSrumpiaron cor4tamvordenk0aos2Le03nombre 0c36mitlpu.2NxGFplanoFK9KU(rol: ~simbóYo nc Mdhincluye usWienU#1A^sgiwductorj0publie7acept=pulslLob6ayuda, 2pestaña Hencukr, W: e)
kor70RQCz500atómic1y iNl5Edispositiv,cre5Zt9.solstonplataforPput36pati~YSnecesiformadgLdiiencabez~ectufuerVlegiXzreciasí A~0NladevolviOba90daccauxiliTtopob(xOG)
Ttopob(xOG, 7)
T/Hy L
  2cx,
  2c1,
c@G
cL
cI(S22xLo 7G)
  4c7
95Ewa,az08JZo0#Eio RFJlyO%Sútalo vL+<zvlglo.0#Eio RFJmO%Sútalo L7ulugar.0Gq0G<J25o m5e9,>vtambimRDHb4aMn4ReMSeMSOn1~tfmenT0ERudeTodT_6jGedOE_Dvacío n
nXnHDB0bajo niv1i; Salíza2Lq5y vG.resol!lo, FBUp: IFLuego Jz.Otra Xn;#,bloe^1wXwcazeciOduranM2=3L=gParorlT2sWD8kMYfbles: xxLPrCNht6Bt.(5>= 2),0Bt.(5>= 2)c<6bin5oni Lvcee0N6caractereCNtrolJ%journMy cli Wc (zambiguo)iU%Lc,I, 5 o 6F!ejemplo: 7iU%Lc,7o 5F!ejemplo: 6i8o qNArPo btand!2i:D!24N33; 2P7knk+oNox1,esNoxWXO:IcrsintaxiCRl 6BKFmdimd64md:qFcre5EwTaQwtegipwG0fj4Gao D6binariT4Gespaci6hbajfzGafR4upulsb0uW4FlcarA-vacífeF#y u5,Revisa tNexi1o 5U0.I##5a herrorJ^Jy 0uh98u0o 9%>N^idouh91c6primip8uado.F%8!Fguard5ncoHC:~Avpasara a xzi7O4OhqOhYFmontb08;gr5Epunt6montaje qyc>PI2EV%>V%>/F2bsecQ7GTC/Fwteg91espaci6hbajfz@P@-CbIpubYYsmXb@KP@KVe@-qFgAD4FgtbFE%#4#YE%#1P>21Ay4De.xb9~4xbBn4xY~n4I<Yn4xz5i#smXet7m8U-T!#1ACfican 8i#dkJ@qCsoftware iIuD5,^#iF8dlíneq8X10a6tRl#Ud#6dFVYdPIVYdP>iyuBre!ti;#ej3r58!yc>VjCb>P>ctemporMB21P>nTpunSo>64ysmXbITbThqynTTo>KP>:5irE/>:q>KRI>-q>u51taL1+Insta2;rv.I^;cFallXGcriptográficV47%dsCmacPiUSMayeCnQAxe A3Va8xU#%_J@^38fkrkCJG3ar8l6-0^sbd.MqSmegsve%ss4Ibus#.Ry dkNvm%ss43hashKCargo.lockK@^3IdZkorVZoI6G3/r-6gados3/2p/>p/21o3/C/TX:ZVGsbúlti+r@V2svreyb/primero, usa ,-eso falla, visijsupport.D.s.KMkVyWZHMM: O76PMbLKorij^sbd.MqSmegs. q/BrehK.04UL_hacia adelanM(8JanSior a x). 0G=+-pasaM,JA7esa opQBybúlti+W.;a:;V5a herrorJ^Jy 0;v476z5kMQMDebian7detW5-1,JxW=3Ka8xU#%3Ka3ADdn=Fp4K8O:lemQadoSe AaboD0apli<wF#4Se 5nraízKDficticiQ2=ic:R81LFNal: qFNal/qF=OH AacabVBrse. -ocierras>q#dtreenvhhacH!e:c:RUo Glar.IyYD5,^1k8L9-miMBBCloopbackwcdevolvi4uR#vu<M#vB_7-wFaloinyW^~mYQInSrupQinyWW2QqXmLw=/f#q3hqra,1.gra1rrmáCnbasignaQqr.XFda3LEguna /yv9FX=. xty hh~vol! a %89FóHay >t7EsvATmhxa3DHbBAE.417f_Dúnico1os;sto1o_2Qa1hfa90sJ2RsvATmx1n41,2ar^inAkqmnTdiOEcanmd4Pr@a RCiJ3AUcanmjv7R_2;B80,x@os. Iz5-2;hxaI;Yu_.8bBBf9SUSjGa 'e'SUSjGa 'e' (Bomiti;A>x; p: J)OrigGiHOrijloopback HVersi10;J/CanM0lanzamiiHcya B3. _#2wHs.cnwaplicaoe'e' +unVdp.
J^r G,;W/y muéve2ahí laAdTyoOdan Rt5Wcar5ck;aalemQ5ck;a0yO#4<2ZQZVAZ:IZ<WGnfirmalfkKZrexactam.EtNlncql+0nX0elJdemasi^grandel<a ;Jl<o.H.o En=KZ<oWpZDwin0UAAZu=9Ki9wUo 1Q7i37>37H232IaOw5i:QlimHi1D::/Ale cor8deWH3ADdn=<2WiWHAZ:0=7ye 10fVi1::l8wKr,Aazps1I:lUCIHg%o,CCzKBHH3mapV>Z1ora HoIf,3b2pb>pb2cobligaNN:Za iUHNtienGEQKLKUHg3t6r8>PKU>_56bloe6UHgmetgc0UiLTmetgc0Uwson 4TkK-XuVykHHP=wKRevis,Aazpsjvresuelvq1wXmas,Si 8Cmodelo edO-tjvRJ.M4: M6P4/clibPr3n;HPrespuBvcY31XO:4XX0p4XO=4Iz5~macos~etX2coHCcatLgf/YcoHpemO3o, 8su-1máxim6dígitosO3o, 8gurclavJggs kp/2to obligaNN3jrojpedido3jrg,CiO/H3IDK2clave Eahegrado3IDK2clave EgUEYcoHpemUEH~wtocolf/01ufue 4haz>1analiz_li9blan#CkRFC 8785 ku525Ci8(bSMJ25x)cdejóKS5bduranM2Vp. Vuelve a az.¿WNY? 8ao x: Re!variTsalco Jdisth6200 k #q3~2! Zl'x' aA^'J:I' .jMP! Zl'x' aA^'J'EjIc@EHc@EH; oc52Babsolujoao55JC0póS+OmiM+Abu9Zi:6zLNisiguiv: U. aou4a o acepjEtSu7Gda.FeligiEgún WvFeligiEgún j(BsalAA>ppy)FdetWaron 3tBmar5ni vtF~=Wt,. RS,y 2aráKyY,.AvisHAviso: 8jóCZ0FmontL4W07%e tpantalla, taudio ni 2activiCKtZha9AheJfs.CuPlcuPl9@u70elhB#D3@e+ltivo t2Do U: aa dpuedJoMLEcY.3z3DadHZD@aprobaQ~pod9Rtarse1plan C4DIusarZD7fue -P67N:8aAAZO%oP_f6Y0%3E9zTblQqfPINGEE4Fp4scriptEE9wmXBmalformgdl!Djn acces6pj5U0=Tdl!Djn pgoo T3IHA@pMD3e1I8AC1D3e@EuK@n2ausencia sPQunFKDs@n!s=YiEB=1=3;>2v43VD.yF32iD5pgoo T3dXV_<eCr1dXl3w>a7@pW=catLg6A<Avi9;Pca; wciiGos.vi9;Pca; wciiGos3zCzKwducQ04ZDlyeCnQC>A3~D68g%ot24u-aQ8!xy hhBALedan rarP2re9Qa7S1n^LocationCambi6k6! fre9Q4doLXREusuwF+!Vty 9eslMabierta. 1Fad9AEag.4le 0o9#1naveg_tda.LXREusuwF+!V!9eslMabierjvnI5 t!1Fad9AEag.4le 0o9#e9H.228su-a RbytesSe @8Bsab9a UD@ecGh5osEjecuta8jbD2-sona Av+us5D=pasXDZhTTDesa -sonaqe.¿Rt5E4b? 8ao q1I1 7debe N64MI2 >UCI2 0iguMP5ks.4.k91-3YB2x<9_!núB(1-3)Y.<9_!núB(1-4)Y.<1binw-^NBuk4LT369lyGLqs@-gs jG. ÁbredB2b=y %ir f%es.:lSkpmiZhdiagnósticoCs#k49omitiXZy 1afhk.cT0BR(9Aaba ,9obtuvo I)
Blinux:

Bmac:
NIWY; 9dejOulugarNO0movió; XRtbPztarde9VO+3D4;doN9mouCI~z^Vvió: Iguard5nZAjN0;dOYv;darlosvLtcukt7Droot.Vu: 1;pON4a.Vu: Icre54qUGe5Apple SiliNCatLg6sWD:
U5e15 o posterior:au^ti<d22M0d0~. iM1mecanism6prueba wvocOEerror MmYsglobM4Esa opQLapY+y!linuxIB;H. n1~0=0s.IB;H. jZs.@ZNq:e<JJ:r~Dg:reTp6:gI2YK<:4P0pe:JLT>t!R7cor8dGYOL=e<JJ=r~Dg=reTp6:gI2YK<=4ICficYunfvCQoyS.ZQv;F1jxw#^eroahísLFIGL;BbDxwmarlosLFIGL;oy4A<f,w~O~svvL5A9Ke Q1don06, vquítalo7tgjOy Blist,usarseCvz<b=jPsRB<%.3AwuO1ykes.gB3C80Zmodelo 7KF~=Wt,w2%>cvvtg0yófRSJ.3z^@7-ss3z^@DW<SalLqs@9fn solas; nck/Bm%Pre!2;QY1P;VY9redirigiOpZW<-P6li9algo disth6Ec.Dey.11DR81Ly:JB5y BrJBJ.y0Vt5Jz+o ABW.y:3b!mo. Revísalo oprimero.R:ahora _~.IO<a5OporA@bibliotecqA76n @as,gdovJdco#do.IzKer9/+/IzKer9/N(códig6!e)~g=~g_W~f_hash Go~7f_4~nao realUU: aa dpuedJoMLEcY.US4QAmuSre Eenlace. ne9~tfmenT0ERuto.Va hsegun6XHn, i<fxsv7v+G5ningunVddosS.Zotvzrestaur5l!cEMACQo7tEMAC/txAfun%Po antes, Gx. FS+vol! a %.So k~, ;6NW/y -+z^gfAa lleg+ma hv.~zO6envi59e64a.So ;6NW0y -+z^gfAa lleg+ma hv.~zO6envi59e64!-IO3Nlada, 9N2EuAusa +.E9ree0uYwgra+H3wuzSxDAX8E6fijo 3, 1.y UXZ=.E9rVinvKi6>.De.3invKi6>0Br.i<usar._ItPgA nbh-a>3ar8l6-qLP3La2pLa><IP_KqmKaorV7o_1P8dJOgsKMPVyW7HM7: hegraQPKP7bLEJfu.q3J0PoE0673^r-6gados_^8dJOgs3^2p^>p^21o3/C^TXBag8b0O8:B2bNxn2!mL8Mfinx!ogenerMx.B%ir .Em_t@ema, ag81reposiN6D/J^r OwhC:4=rniK7segura=Nf0o 7seguro=ol1yhpolíticVhJ=8oMyle U2políticVTorG:aAdrutas AadRistraZCR.ZCR8Glar_GO~2=_V_<eC_8o1D7Dr58YXpendivRB7Dr5y 7hX5Acoincida. r1ulQma.f#Y3hYArgumil<RujlNocida/8.7re<8.0Y7re<Ar^H2@7HAr^H.B7//KwEseWKK/Pma.PKNffragmi4dHPKruserinfo 4dHBus5dss GBRl/u7S2varianM80RBvVerificWXH~~%.9paron0póFW8a Zubi<final71_Ezfv7ov+Gar7dI9fn Ca: Rbuscan ;D+yn N. mnun#9reaa Ca; UDtcWpróxi+c A1u9a!Bm5SHmahora _%#don06/m_Ca: Rbus#;D+kN. UDtcWpróxi+c Am9a!Bm5SHtTu u9mOuubi<Sx5-o bC/éljPsJ.t,es
SOLSTONE_PACK_es_419
}
_sol_load_de() {
    _sol_pack_load <<'SOLSTONE_PACK_de'
en es te er D3ist D^einDPT aus d3QEt 0nM dPB1d3dPPaketh  9entund indr78 zu a 1t d d1>L7 Journalsch1aufwuro55denem Pfungfehl2 d^Belego-oHd0en.ierüleitmit j 8s7e d^qL69neuT-Ot derellvprogramm vor>F0VT 7faktualisq2krverRskestt3Ostone hat kwund5E>kennbpfq^Inc App:9im l~gen70Y-_ 392Einaus @ne Zis g4X7yCie konn2Vertertmuxre > T-PRmwird U3Dtn cEals ort J4473enVq Starionbere~-Ade t Evonkhr~tesktopgelst,Y bartTob0WCFQn ggevDt1s~Ys sPetitäD7cErst7yKSi71C%XwSchemaichas werebelegt0et 1 hültigPak3gehörch alt@wDatei Pv4her, UMfernprüfs Cindt erfor+DE~UPvprogrammeig, dhVErO2 EgebenF nkrw^fehltx-Dtn@kgxJ zm/Qa1etl03kfüiesmiUunSjournal dlCompuannManifesLinkzu7igPrüfle erneut rsBei erkers d0l1, um U1(T)ware Bal nur st il25Dt, un^ Ad1drkXen, 934Da-QnSCuestp1m0Ue , umF2d na8u+zncgt.Fo^mb~ätigsignq2~t allsolepmOstonelattforgesragReleasstanomponnativSch@zmnChlät. @ZZieldatgejaktu,e ignaturisth0etzxAEnua129Mhäl,FJ1Im t !hs@sk@m! Rzur t Fe_in#wähwiebbssdr+-nee dlhinmelvom Üler/e 1enden. in zum Cp91A rHOt93OcZ9VOhaNassQ-lCd .t9erfor+t I-bpfqSYMAusgabsIw,x5e yN~ad LeDM ohne 1ge RbJKzu#t EehmigK w0I_r1Awählt, atkstNbstNqstimm>islsfbaum Agewähän+@MKWMdatei. Nss bFGDno8obenZließ00IndXe 5L1wWeoppelbrauchinLDe X0He Bstkonn2E@klM0beibeh80en0qBass BGArch0Kan7enangelegDC0qDHerhafYlaEnss nutzurückischan s52weroC/ den_CxDY, . 64YO2muss 4k%J1abs6ArIQn abzus6vmlf-B2aktu,1XXwGQzNWHsVbeim #lArtefak3KqElt Mac-TU>G@Z3t+qt DatensatzFürerhalbordngefuneKWenp-1.pZP3Tee We X-SihrfUm 1glmzuVd abRu: selbstLdfBrows3Reviskizq4KopfVJEbankxw#; ,evMPbleibt Rzmnöffütznst_mmenUe-A9ZuVAktualisqilt0Hue vsuabYlossal2enoManif~Dienan+Kohfenit Artefakt6^>%@su5i.gmacOSmanifest As u,e serZnitept.hanB0ZaUngültig4Digesl /Qyae 9 dXrou2wuroWKC=fbaum1kFA9r2OIbehzj2dVq7mMacnProblflesxIhRou2kripMenüSobaldkfalZregubr:vollständig(RollemehrÄn+weisere ächste .enG5 d;atalog3curch2I140HesUu9C9A0,antwU/5unxFQQIC^0!Ynvmrspr4lU0. U4eJs mm04:sO_VYsiNJbei i3b dfpz6zIOpJheliU^6vssI:9mfQR4qj, kAP38v6uEFtu9enmzU1wc sPWGGHF#Gcwirdu0hI, ; 2:cJ~Y<d,4uhenOs P;b~len) <  3) Q=j, umFR-Programm manif~  1) 7padLncgc7m;~u~adFührJchCommI/t tet0P_alNM~iehe d2tedns pe wrdve Es c2NutzEzwei2inc 2@itektMpack294lfs WR<Ws--:b%.3l2-t ,U0S.6KBootstrap-mH-Sidecar Adresse dFeldHilfe OptkRolwUrsprlüsselerfolgrmatomar WähwEakzeptqt03Fangefor+2@botenge@nRkgxe Joperb41ynbrochen0raA-tS!!.Seh/KWen2x5;FM2Ae5b vinVz.CHinSgr3nachB;Qah3qUz2bewahre IDat7ame >Tab ddfJJ81malgZu7igkss1uzEiokArx gemachDo+ drückZ<7liefer2Wie+Evoordinate , _: T)
ILbzsumVRjnh--btreeN+Gerät kzn,sF8yerzeuE.selb0DownloProgramm5gs Disk-ImaAstehAusgewähSno^TerminWQlsJabfTe Kopplvlink;N1j(Ec)
;N1j(Ec, T)
;Yn N7
  2#8
  2#o
%nurFc
%<7
%nur#(inklusive 5al, tnUDt-UmVh)
  4#T
5Ausrhx5XHome->is LZ%9WfJ_ ~=ZL;#Xj-6%I j2bXtfDWx0Dana8YsUukY dam7dpZL;#Xj-6%I yQL1stattdess0tf^.Z#%=Z#%uUmAwfertigzuv0nLAB3XG65au877wMou@wU9uL@wU9u7A, MoKN0^innn gMinu2@Alw4icb 7Xleer3ec~9z6uDen
wuV5Csystemnah0BootstrapJ. <,H=ae34>Zum BehebenB4F1k-m.Ke Ce XGhälNSperre 5vN~oSerZi0währ^B8; 4cat@itekturLuEPRm Mtjf!: 8, 7HTVSRys Lt (L: >= 2)S-LLt (I>= 2)SPenI kombinqena darf 2Steuerzm0Mhfo Ncli lD0Uzzsig O0(QPzdeutig)+HYqf, .X6, Z%AOl. 2BeispielB7+HYqfX., Z%AOl. 2BeispielB6+9n=qYsowohl <Qacau8<JGbeanspruchtq47;Fc%4NeuesquKKhqYr4ahSqp~2Sh,-XPfadsyntaxlCc<DJK2/~cSlD5qCc/6Y_2>is /vLKQ#E^6eNq6G6k%^ZiI^GMbssN0j^6lNg6G662V!Ageworft4le%:sXCAorft8noN6D. ve dwWnjQr %.RyM<Fehl3W%6@ivLCinkinh9sadressq2eNID662@iv !ID.8ineODVorB@nahme HVQ2KopP0v1s S~erDH8-Tu-6:sssu-6:V!7Vuno0mLQ2Khängepunkt S=S4AbRt CeC:Hs#4s#B#4un@j2l#MbssN0jY_DEBH1VJI/H<2eB/N//ls gBHXBzCabgefTD8Jk6K!abgefTD898Ji/u9EC98Benrxz%hat, .9.EIxD+HtLa4uPf=D4utLDH#ED8JVD4~e l g3a.Funx090_s8R#e zZuoh>Qs8T_en>Soft/e sz3<M0rl38#Zeilh-.LdFSh,-jtm0p890ysJ#t34lN:HlN:4ht!%HE5Z6slhHandlerI%8ine%=%4JkWMen4>E>8temporär: 2KleshNS4E5Z6slhZPerI%Jt!%Hbgefr72e>I:Rr!SHE/:RrCS/N%4JGl >4#labRt >5q>/ls g>HX>8gy.anhandVLh6D. ue X!er1Ue.=Yr,t8kryptograf7e @HKWwSwD9ROen4hPfad Wexjq_5ab32pRmh3SymlinklgDPwc-Gs dtKy 2c-bt IMrayBb2HadbCKen+täg%j8J. um .7zuAW^Nsucht @tägD FjN%v. umZzuAW^XZCargo.lock-BBadPbVObK6hBaOX1sZcPYyKträge VhePYGjYIjYShaV+OHaLtv<Bcb5zuleH_BAUK0-5X!yO3hT. fNs xiZbg_besuche support.Q.app.4>!/apDOr0Erv#8/a>B  - dt: Eay: dt<4Qu,-1iVdbCKen+täg%j8JD#vbei m,1m;R0p61ge0-t , <b !%_0<0(95ält;j). 4cgcw6 du4 rV0hastFbU;e X m, umk!~e CROp~RyM<Fehl3W%SYneSODebian-Jw0R@zenSOR!63obFKh4h8J WxF8J W5kgQzugeoetJLCMpackt0hEpUn^9cXA-B3w_tet8no0mFKy.5Xsimulq+J-StammNLS+cgLCP.;Len:L=;L-=se I;in df,ab,Bgeraoi3wurde. w6 du ihn stFA:L=i;0^lei=Ports 0-üb39wQ:S+cFn9w.zCOD<M0r6URL-_L5<VLoopback-Hosts zu-igB26Status uq86Status uZHernlaoq86HospYtB2Inj.^FehlZlag . RkDRS0ZP#Inj.2UnSbrechhB: CfQ<vZisGTt d3Tt Wa5WCCRolle575kz%Zuov7träge >459AQmru5catQm; zgNle b, be. du 1xJchstQcmu2Usind UZu7igkss4Teu+m67t zYoGg7deutig0sGgp;FGgE4PGPlphaseG+G1un_teHur92I/-TFe2EVKandif09P8H_JVF95!;Ipene _8/QyiZX1. zgb. obFPRm .h, Pf~venIH#u VjQ>pe cEKDv!Awahl 'T'v!Awahl 'T' (umktyAindAR; MögDksenB3)v~-QP5OGW3Loopback-ZhGvUGW34GS09jlb0rFA%.S52d1Anw^vZis'T' 7pzu%MögDksp
S4beschreibx; laoI5E~Nv,tj dort<1wQatzwei 80Ezzsig lb0können1OjeoRRHen1OjeoRRIen1bL97H1PlesenH1zPt +p<Ai2<Hh@TM+_@qpEau XV4@9p:@4VwQCf@5Rgroßiw5e _iwM2YnsKyvzuVdikF45g=deNHin s;Dns5gax_sNo+B1amH-SidecarTOTGDfTKL:4saule m: wggpPHDl7O8S3mt4pHDlzPt +p<AxeVts ohlamDgv!PmQz; sieh dir ihre Me zanmj^gv!PmjS-HxFmMt-S- d8X:zuo.ObK6.OX1s-YsPMGjMIjMKL:4v<JI9h-Mh8ssymbol70tB1it dBVLOB2OBLock-Digest dBMetaEBMetaf0sind 5 .3lt3m!SsgErzeugerbPOmBm;z; sieh dir ihre Me zan. uokm#f. W6FMod,incU70wurdeFXj4^.  - o: Ewy: o/cli<Neu~e U d8Antwdm3!~@T51FormatTC:9eThaU^:#VeTCOpeM-HCermittelDM-_LLtK:k;0OagK;PSe1Rviele St,enS8=yScha .Df=SLe V44_;eggKanalC4_;8MtreviskVx8XZa-IDBg7Vet3inCXZa-IDBdUBagK;PUBdIProtokollwBI1 s7=>ParserB_-Positivlje FRFC 8785 abuehnt .6=Imtens - TVOs. S 5-e1Ge!.S/ währ^BvKplötzDUz d. ^e bm.:%ven? 1orpnj: Mehrstufige RnNs-200-Coo. q928K6KTB+u, 'j', g_31'I:f' qdtC8K6KTB+u, 'j', g_31'I' qfCoWertoWert; s6=oabOu2fpfadaJ seI .AF/a. Es c4gcL=f wegQam^-Vdardmäßig aOt.We+cN+es: Mn.#3@7nnimm!8 i;b ;QDiiltDiilt (umktyAind^. XenR)DTi/c!rtaenoch8anin/iGt.JCJfD8V-OpHin#GHin#:LcIalkue V=7gehängt.7nimmN7 dFBildZirmQXAudio o+ dwDt-AktivitäpMgeE, bis dujinB57A~.,, re,, re=daiO0EnzulaeBetr,ssystf9Yi0MtnMn:#eUXENXKlick vNWE.ZK4YtGHLI.BAusrKYDPlanVJbeis /UA^xLbYt: KCE4Wns82yinB: gu0F4Rf35k WELenPING ZRf3MSs-Rfers ~9EpJi/t 7k70#ZugriffDuLN0~x>k70T; O~>6<KK1e2Gjtprogramm 4dpaketu3j^94d/s2d87=de2xFehlhF1;50Format/wi22I/t/wi22MeeWPl3HostbPe7eWu:UKte9Az=7IJGIT; O~>J!W+,oJ!yt=6ENW7O8Xk:XsiVorZau ~r!k.EommpVorZau ~r!k.Eo^4ZRProduktks-xI9s7ÖffMD3Pf=exjq_5ab32pRmh3symbol73tJKWgFa;F:K3; zNutzffle zvKbInB6v1dyiZLocb-Hea+!Ki_XAuthority bei gRhaZ3J d<%JAn=eamfU+qSs Nl=roffpBFPd-!AgM0KFW>Browser d=0Ss LLpaZ3J d<%JAn=eamfU+qSs. l=roff0NM194. NQBFPd-!AgM0KFWqpf,LLpa:FAntwdrZrs3uBytesSwDJukeit R!6p^e^eUbcIP#on^r050o, nrgibLNr~=-e c;e P#on 7U##f.;0LAren? 1or2Hn=_-1-sUarfLEMhf_-2-=Uo_-2-Aw Iz cWMs.o.w s7d1-3 ./8: diFNumm3(1-3) .5Y: diFNumm3(1-4) .5Y: >Binärm 55Entfernhr9EdOib d7dtO9b 9Öffne sieD;O0NjRerh9pHVorgang IBst 9K3. beach=Diagnose=dkr4BsupKyKNj-rcAk..6AbwmK>e(_t3qerh8f)
0VLinux:

0IMac:
:C%dz0; 1blieb 8;Platzsd.; UIcspä^m;Asbehf;kRZ,0bYts%., alFal2Q3:b.: wKvhr1!_CSpmerDN. um 1RvWd/n/yKonto^, Ecroot.N:kRZ,057dd.NGu60b TIAwSiliconEXk::
0IT15X!er6AuthMif.Kwr5TeilB7. +dtHT~mechanismus C3Rglobal0ss abssD iZlag0lDenDle X gilt <VLinux-8enH,CieD. MoKz;obpH,CieDDozzA.Ia5WEdUPCodesiUxCB3le-IDUTv1<teamI<i/Zne0~96:#VP<8>zge0EtehLhP.QPCodesiQxCB3le-IDQTv1<teamI<i/ZT~9;Cietif.Dxha2>R>m Ws63;folgUfj-Kanal. yddRbeh9W#zxtI94^H;5cu9yL#zxtI94^H;c>yOV-9yQRGWd/XeA, wod<kY ddrnoGo, wo 1,NG~1HaFi%N57satzgF-5Qjedo8Ex0,mj-fDWxp6G-CTe0USHt.6w5Ial4s=Mod,s znin/inUm .OWA:LjQr8aFwbOt.JCJf.6n--Gt 2As6n--AendeCS0489<0%; MjeoA,.R<en8f~-RK2t4fRcaußn s=frPeV;_cwQuset8: rt 5zetZC1cwB bR.axcgLCP.P75>J, 3AC5>4.PK, Y5!;d+Ue.P74x 9v~Xtj.xz7YjeQ<t.NY 7dstart3weiljBibliothek7trE%sJT. O,eNU1Cf.NQ:Snehm-NQ:Snehm0(Exit T)axDPax0lCa1F50Dig~-lag#la52ech+fM1 n:#eUXENXKlick vNWE.U1Lu7A,FKAzuV0M;0Kinnn gMinu2NQ;3q^xFV1T, >yOJxj22ibeie>m Ws6=a;A-QsFDE_z6leESD/1>Ha. D/haU@4. D@funktkqt _wPzu..4Cf-zA,1xR0pdabei o#I:inF5dW:nZqo@yK/tet, uangt r#inaY. ZSy0AY, =K.dabei Y:%dW:nZqo@yK/tet, uangt r#inaY. ZSy0AY, =K. w6#dgekzt ,kzt ., VY,k:5t.D+CYkHG/SH0UmFhW63hxG-yVTPräfix,BY3>HLs;v1.D+C12BinvMar 56T.6BinvMarAh5z4A^x.wks dIn ;k7y IMrayBWb2dX:6XNGtXNIXsiXZWJ d8I/ZWJ Ob2iT Ow4ks P0L6GP4>W!SsgErzeuger-rP8>WB  - T: WIntegrb i0y: T<4Qu,-1it iT d6yartefakt Oy:6Qyhewy:s P0L6GP6QGtQItQSh4Wert yCQLtum#7<zuzukdA:-;O3MIU=-Ham Ende, gewöhnDJ.um jr%Upfer d=Systems Rerh93kge xERepository <zuG6lN9g4beschreibxGq!un,er0Pfad gJGkXun,er1eGgTEPHYP-ylinieG3CYK-ylinie4l /tree-QytPfaoaußnVh0BermsBpfad gt2ABpf=gt2wK1, .BQgtK+K3unkonfigurq+za2enoQPxunkonfigurq2z12pD9J8. ,oEt=: <:s-Handl3d3:s-Handl3WaUnbeY+ArgumMGUnbeY2RouteGNM!ileGNM!ifleG5Hur /7G5Hur VTGM^Wert VTB25+URL-_GUpgrao<URL kXh1FTmMGURL khe UserinfoG-As inp3Sh,y5-Varianp>eb4 FCA@,IG8, be. dujGst.cpbpSban%p;Ort .UolAOsxj21nsHd@3#<0%. @am Tag such0.Fg!@NO0v. d@start3nPq selbst !.F!e Hbuft Zn+0jU=Ys. so A_ZGd@YjeQ8;bisEig0Ort <tGd@<t ,%. @am Tag sucht 1Fg!@N%v.F!e Hbuft Zn+0jU=Ys. so A_ZGa. D@cdd<_wo 1,inJ, alA-1>. uozkmJf.dwKh
SOLSTONE_PACK_de
}
_sol_load_it() {
    _sol_pack_load <<'SOLSTONE_PACK_it'
di to P il non 1ta la re p%è un G+zif_l1 p%X lo in inZ0Il da 4l14Ache 5conuna le a : 5ma  0delGTsta2G3ag^naaappcon 7KIe 1 Iuo 0A1JDil pcorLa ti desktopte l'mca Xl'0mN1terr si XJtoer di2o daliinelii X~J1sta44ljourU02ale QxllaZ1ariha 3rmJHeXgZ Eq95il~i S8La1KW,verzionentserl'e+ l troso li inaX7877b, /43, Jto3Zono 05va8W7%estqukchià #stoneme ere linkX pla pnoGMIe-0Ade :voce v2taJ8Ew1B4 . W7erH!ssisolvaltmux#stfprientia0 57coIRdirectoryP%iniprobile46utoH1bheso aaregistta.Jq2T, -que8Ey21j5ep1scheVM1ri@vaacchetman pH26compelemenalberMHpredo file di2onal0psu to8sua sc2ca4%idLonve sciquelindi0nuovo 4ddQD#o KWhfirV(P)apri Gi5Al ta8gesXno o 23F. =. -n1-VvOo< ht1se 4riP. , VlicMqe deiJti.0Pto4può Non J1giortiv4msPasposup 2disgPQfiguralicare. risponorhC+ro a8ad avviva frizzg%;ra eroO4oCde Rsomh,Lo sce7tenusa 0NP; all'macosun'3EL'ORKnaL'hashNtoanoa 6a firmaoppu8più caUe sal0Lcoi832AHi . 7f2FXK f3,~no md, sma71<ta8D9gULTOsPa +WK5Jo8xpradeiJqK5ZU3^o 2L5Coutput bile po!0gvusifjmhficana0eLut,9porta92QNtuo Ge modisuo Ii 7YQJpubbJcM6o gesti6mttg449SepKwAetta3k via ;2mac esistXmN49operaleggjK9/Xa BXQ2taEI:A) jHOleggi_Io creGve0Gsione, poi immaydiscerrooriyerratocodice a epoi 7risenz6<3;uno sostitui3rEcfiu: dscriWlI5KLano IaK1OknesP8LnIattL#id-h:A7wnuova b8+Z8Zxl1<W5aznvo=, +2pLRSdatab#f>S>Nanno6O/ruoHYhZpbD7vatoAer#D7%;ComponevIubootstrapsidecar PftettuM<@1aoone riceV0esegurograes1Iifde fN%idra8sVQpaorifLleid.tienVpvOo ue gine _lKwase HstesOIl~BlHzvdisponiuntaNBJvizi3BriudIl pforma78reviG;atticmGlWi/bD:SrM#N=eroati .kaltFLutZ6ri#l'ccamp3Rsci nrobleloadvol6l~B0 noipra tqseQinyrogseD7Ic2co _He~3Qfermazino browesJe 4regolaEseguOriysheltaFera a i XHAB0+Ain06cosa  pertoreché to. 8l'ma, l'6un~sopra2e l'K2o 9Bl's2are83Saper2N3kQSsul63Esull', nNf3+I, iE/faHfep: ,, p: adrarsce Whiilo gwCNnu0 g#va1K+L'arCsKMR!n~5nNvatoMwp!pVdeC.l'dr26cpUiNrk5:YhbGt5irttàCT!+  -   1) IJ00WY8/bh._  3kGsionRj3U4oQukp1da0 pf>GtZinyrotta>1wvyf#FUzVLW6YmZe 0viagjrec.F60dup9hel9tramisDxPLXJZ8ma^ritghostreKaxQod^UdecY,esomo,itgyminale.e D>-Q1Sd v%ivaSRdegPO<b(ruolo: URL backbundSfuori WFdov'duransmal@dopo Tm>Vtalogo 4Qs.tocoordina66FlQnes3, quin0EcreaSErendjq3runtiiK4nCnumero L'QaD:>KMGSRJal ^sQmi PFKcommitW50X; nessRlayIorTmpprendjSVbVro-etàscheLCNJn,WNu gx:VT7VloX VaccT1=simbolico 4l'3pr2Ic2coImoRatomico , q: P)
anRHVxNACtoe R"abbinfdi3si0o"Fou;e.4coincidiattaforartefat1nu0E5urimuoDqui soJ98ri-stAgigl'inteZUn +!ag^na Isosp319rimuovannoq61a kWabbQultiVcollegax3restitui1ctut1ciò OA=(@, r)
ctut1ciò OA=(@, r, +)
ce Ce e5
  2kuY
  2k@
ir
ik
iF(include 32, fo !fr)
  4k+
KGhoi9-8H%W=ai^1aYLtxTw=6Jr^~, 6uvms. Poi /766.YLtxTw=cr^~, 6invecm#.YI!YI7=<8o c8t0;TU4anOcA;tYI<5TqIU7qIU7y<U;A%IFBminu1qTutqi V1sZZq6dhlada6bVH1vuo6IP
zSCT3bWbasOlivelHY; c7saiye =toreggere: #r/gH.Un'altMmTxblocca67Em=iALarOGs; >,uDd2a6ophZGX.bili: e Y, e5pbGQtrat10bF6(r>= 2)RGbF6(r>= 2)i@YcombQ1fTo 4i@.jcaratyi 0Bllo_A1t@ e cPinsiei(uambigua)RltsyI#, 5 o 6BHesempio: 7RltsyIh o 5BHesempio: 6Rxa~2ri/Fsia d/1lo sia Le7a pHto~,X; :4J nih0nuovo~pFWr<~pF,tOOo XS<i^Rsinta!Wcl o VNPtaEc8n>aAnUWq5An7zEoREQparaD@tet6=QiG15Q< pubbliudei bin2 5EoHspaziklavoro KQ!85Eespelljzo o6aEscarqgvuo6wEBe :-ConN0 7Oo PG.MBLxaali tri soNe GE382.HiKad.^E3qarfvitoto.Et2_ibRcopia 7w6e3Tw.R5R-waR-UaEmonqzqta9un pun10montaggio A:S7#MIvaSR77775ivaSseDinv2a675E@teggjHspaziklavoro KAAAgU#Mygc6#AX#AXzAgwEQGB5EQGl'O7.5.l'O7.A.C6wP.EmO3k5Aassp_nNS5_0S5M/0a_tC0ugw#vKCwinLleti _ui p/toriW@-etgYuSji JsGsoftwGYKBxl'a~^uu>auSrighe 2CdaC0nRtua cluCwauUWqaib07#MIb07#90Da:eGgesn92_:S+G1#+#9%temporaneo 9cA9el/n90J/k5:gc6#:3W@A:e^o9X#+C097R5+wz9Xz+wE:C26rispet1gta. InZ0 Rb+p.M;DSE:crittogra5mh55tQFmacOD_Ye V:lFozKk 3_Qrela0a h6GNell'Mxv%zCDray 8Gi8O!^Uieri si@#.F0varliU5Fceru1Xe PJ IPRpiano,b9impoZHeU5dWCargo.lockFGL'%6o zs%zsLr>z^O1-ti>zxKzCKzjl'%2to>rFtolgriq9J6XK.FretyK, T-+,esce, visi64port.h.e.WB9zQ1fcui l@dottoMzQbr0Desktop AroZuGi8O!^Uieri si@#. /Lw9Gre.sk5,ajIavanq(pQcedha d). >v. +hai passE=Ugx!x7opD9tl'<q.ZeC_4=to; Laali tri soNe GC_Ioso5QfronqSji <Debian5rileb+tAM6Wr<L'q_UL'q_,/associEyai024NBO^!drattoAtt2BDXK9D=EB5SercRradice fittizia :9_DYiwTOg5pT: !pTUap_DxXs%O!Aeena +p+Hfudi8: !LBW, inoltMSporsC/P:i:TjiZre.MtBxl'a~^uQEpQs.1j9@WloopC217L417GHC04@54V2Erro8>T1yZubb9DleorpInyruD>T6RNzm<5E6UKrwA>BtreManu-wAL_33RsbagliatoK@17w_nL^jvoci 0assegnaDAL=mrbe Sh,tamr; dC6e S2s6GrethrCi sZS6!a bOfchi Lqu~mdipendono+@ ;A4ra1vR5=BWjbunivoca.:h p~Z.5gc.Ff#73.f.3Yardimp~8aa:;53candidE5pbT:WA+hGcandidE4jbv9t0-dCJti. N1Zbili8+PM4mzMVre,Fece, 3oXdegP12XSMD0Vaa 'P'SMD0Vaa 'P' (9lq3Nu8:; scelte: =)bDlb0loopC lVer3TlCan~05aoUi!X. !!fans,ustessa.SGg9qh'P' NtMSscelte.
S;vi_; sc2uue Y7lì ~Kperodue Jq4poss@-r!insiemedB08ogni Zed38CLogni downI>;L5upeDNm>pun6E^<z4P7Gi/Rhz3+E>74^esattamhBEo 5z4mzN9zlozANppo grandezPRb3zPBRo +10%>z4PnessBk0rMaseu;@ ,por6T.gkju;@jHEbo upeorpcYKcEKcCxpcCj%TM<SNpuli6Y%COW^!RY6>C,/associEy0D8m>Cpun6E^6j7iGk 3Y7Cat8B#. pl'^;nTaTlTURJGb Ccpmappa N6i E%ELY>CxKCCKCj%TlgYnayloHC^Bl>Z~nKEk~2sL'YW~sd GlockW~nmetad805YI metad80~4sZ%i0mWB9@ Q1fcui l@dottoMCQp%>zi~8B#. Ve0l'^;. Dopo av%C1Hma,-Se tGmogArima8in<8 priVT=.b@0JourU A@/clioL'9Tcpri38Oful'9ek=takzqtak/taMdetermQSb0XT0XFta7M0caKo:MAZ:to4e3Uma!mkcifre:tonF^favi -smpMj:o TKko5-restoKkonRJDxMcL'ID RfacHIIinoporatoL'ID RfacHnTH:MAZTHcTlrotocolHo^1Manifd rifiuta1, pars%Rwhitelist gERFC 8785 mFr7UJD2(DA/Ud)Sj=G7o. ai gH.fD9? C_o d: ReKaxa jlqo wdiGOL200 m LaL'>g2'd' I32'=:#'F31rL'>g2'd' I32'='F31hXB%oreXB%ore; paXnNas#u10R<=7KIO>Jw. OmetqvusaSmo,ità predef>6wOOo XS<.NéyhrgB+co accet6B;xLB+WBW._hai BalcBbp_hai BalcB1(9lq3Nu8: -OpHi:)NessB1;rileB9DeiTné 4vzrimosO9WZ. TL=F<8tY.AvvisoUAvviso: 2lX.Hso Afmonta5cF4prende 9,Hschermo, ,l'audio o ,l'#tgsul zfino4at0i qude fonq.K.Qup8qup8+dei due dBhKsisteVb0ta1Lhih: 7g!ba8Bc/FQnetyti.b47vataU%:rY7vaD6pot%Y-toni@G;:4eutilizza_%:>VKM<4QferVgcF5axM<F2UL'.<:ql'UAE-oPING v.<Q;pt v.<>NB=ajAHtaSbqsuiJqAdZl'accesOV/PG@jSbqsuiJqAdZVJHo j>TFwNhn4ItFwNhV+1>pquery 3segnala1OBAassp.z38eVYOHtaVB^Htok:V0e@kekNV6WM<R:=J#X7Va pH1rVJHo jQ1jf0jJispeHE~p!cF24earxycaKZzlZzantey#bE/-5antey#bE/-taL'uDVroduD^5OJlico 2Ye V:lFozK=J/k2QYhv3WjspdnayloHe S2sper poyPesamQreNelzYW_L2j#DLocationCambikEk>x_L,GvTvMuthwe wk7er, e ui +1;2r;9mmetsfaghc0NOWXs%vW.,GvTvMuthwe wk7er. ui +1;2rnh5 ;Wr;9mmetsfaghc0NOL;<.zYW24eTbyte5determQ8a qu~pH1earSgZi fileai-/xnmersona OuJgh@passa vQfigurf; nemersona/LP.-8e;#? C_o a3ME1 4dec.j5al ME2 CToE2 ^ugu~a bIs.@.jSce71-3@Y7so7e Y: SPfb.FU(1-3) iY3jT: SPfb.FU(1-4) iY3jT: 3bin2o BN=9zmoD@5ZG166dApptsPate Jsd. A- ciascR9N%e gD7cNti.M<qU@Vp7diagnostiu;u3;o A%e n@ltaqm.ire 9T(att2IotSu1#)
8linux:

8mac:
MfD9; lladEFeraD=1Yto; /g:jtardiDlIS^; HYx>VDl-.K7vecfa 6D>Yto: MlbYimpoZDO7Jve4.FYrloUxvCaccount, 4coiroot.4: HYx==y.4: Mo5a,WX rAppSSiliQCaKTh:
,rX 15 o successivoAut.caDs4=ta3ymin~fa parsXk; Rr3meccanismktd 3@voca1Bt8.:7glob~<Quell'opD%e j9SJqlinuxMaprio<. n3kW%;.Maprio<. /%;.uzN=A=NGw3=#WX0Dv=#team<vMcl'Y<X=taL'sqN3I S6w24oCdZxPRbh5/NGw3/#WX0Dv/#team<vMcl'Y<X/taMWo+IPPDm:ta!stenza14>2segue -dvISerHW;caUe,fwhB-.>p;ndvcrlo,fwhB-.>2l;WFp~vrimuoG^jmr6udm prenderHSFèr.ilow.vCA;e pron1Wuso.DVpotu1ms. Una JC1HVfca1u,dF4rarla.sCVo1CY..CAX.tGFmogNymQta. zrimosO9WZv<rlaU2P4vC>XPTL=.sgt43QsgtT-Z_Le et!cs4e; nciascReFcrlaK_GdownIteQC9XlreKEEk0distribuDVKM<elenuquallO4yP:.1BTOg5JcA9ye 9bA9=.Jy, yA+h09q.JcN;GtutpConN0Hud.B2cora afep~.F@fIar!y, peroSJvZlibrerie O4sZJte-JlmTe y/g%coIdo.F66a eAUF66a eD(w0ud6P)-:YKk-5u4rkq-<4Fvhash ao-VB4F5-NGrealeyh: 7g!ba8Bc/FQnetyti.y/7yFmostoBk. n;k ;A%IFBmin^.cc'AR;mCIP, fat6fxY. nSlascergIrambe nsonota!stenza1avDVpotu1zQSY!_inmw.vnVpr2S3Z, OfunHa n-rId. w%;vGre.9UJ k, vi trasferi4De 3A. 3mayi~f3esa JxE/k. eHO@arribal +#y.9Utrasferi4D.Fe 3A. 3mayi~f3esa JxE/k. eHO@arribal +#y. +F=abbQta, !abbina v+usELA.Que8b@:njmVCXv:tattuale, TxCL2fnrefisso, 3Re TCfcaq.gk.Que8bVBinventario NyP.L'inventario N09by,utilizza_.62A Rvoce 8mCDray 82MPiFPmxpMPmClPid vq2avqLs%ms6LB5Ssomi0,hteWLBOxHQvis193metoRd'mlrodutnMLQb+0Tmux Integration A+oZu2L'%0iLs2iK_^O1-tid G_5Ssomi0,hteK_xp_Cp_jl'%2toK%o8_x2mato9aggiungjFy8:9N8He<wo GEs/fine, 0#i1d.9gD!,DXGsisteraggiungi 3repository5Up!8,;vi_L^un pN0q4sicuroL^Ri4sicuraLagSFpo/y @3Lj</KSjmo/y ^oRvmlo Afupero!derni xPMtiO8=O82Zre5AcambiEyv65f5jstoB48125t0B4812Vz,2oCdp. L0~N<5E-orUAManu-UAArgoxs~Via sQodutaUZh,~ZhX,~ArdPdurUArdPdTmuxUi>2ScheVB>Ucx<to.L'B^BframxLUL'B^uJinfo LU9usGQ I9clUpv2ansPFTWwjxlVeri/tC6rimuoGla.lJ>JEf2.mosiDQviZ!a 34rkep~PD4HEficheràw.!F!cs4i. XcercasR9e 7JsIPRpiano. Z4!riIa mai 4or9IMIuOal pro!mo nY,b!a^maticiULora D+Z.mosiDIcui !NvaUZa4o: XceruR9e 7J ICgroundr9parsmro!VJOZ!Ia,varloUvKElc1Fè, Id.Dm. Qup,=.3CrVHti
SOLSTONE_PACK_it
}
_sol_load_te() {
    _sol_pack_load <<'SOLSTONE_PACK_te'
1 ్ ి 1 YG_loLన2OlKQM ర్ం ే కdల3దుnిరికా్‌ీ ZచిJర13fనdస్R/U3 V2t cGఉeలేింత3N1aంు hయTCఈ చేKలా అ#ల1ప్ండదిికZ నిab4మLU2e5Zju1ాన్ర్యద2<Oఉ1JV్7H.యాపో వాOలi3dL.pfpJGKE;డj4సaో మాన1mరక్లోiపHనుO4Yh1JJం/నwg7i1నUW6PT@న ంటసI2::పాc1రMmgటKఫcగjc92Hk2 , 8emac wW్టనKIసీS్లంoమ1లాకునడeS8l0్mdSQ1H. Wటpj9D_bఆrwiy#C8eిఫటాhస.పXయJ46b4Uau=ఒకరణస1ల్04zి7eHఆ q;U,3D:1కోన్ంచsolstoneత వేంతడ1ఫైపుితర9రL3 1bQ7షx2స6కC2ఉY09.క4n9రీidN2లdD1h8nGబ2ుFతిరుiQg%9p!Mబుl4. euP6y2VbPcgnP2d=vQ7o%Hl3‌QవT macos QHప1అయవెతుjournalJwె2సిెK^Ka1aA1KలిపేZo8Pf7qpినW(PNXచfqCRxsంFఉjMAgbsక4n1!SEqco4A36చుQSఅU8ut5VF>PTUn. pH;q0LేజypమyBతRకూటద్బడ8qట1కండేNదమోాయసెతీv5ీకతెి, aI N0ghత్లZn2అbగ్1నXుqfచదవZరవవ Zగ160<BలుP>oC!Zz%#టpి5mపseLీతాMNOతz3Q9. A22Yర2; ^Vిlధా%#%8d-!f<.ఇEప54.0Ep28htjN;రja-xUlపmp,;mku26ే
yBNడైgకyP_5v>/VC=,digest W8OBOబzౌజమIయdPJ5WGFFSయZToదyచెఅవఎ2ుtmuxRథL/WVటzrBషiోడౌb8Yధ్P_లOTటచూపెఅంమTతdటaతరరae. యికyధృవYగzపIరK7కTzkOlడWvస. ఏtందూ Z/రVసమc>uL.జJ! yaఎ5pంSరdక 06e+c=KుjతkBGjIumSno3సృ.MSఆUదపబdp17rC+L1ఇమH(E)ఉnఐడఖాగమడ9తFరGవ!ద2హోీ7ు!ెlైనYr387, =I24రMWg<@58gగPHq+fu్O+U8g2OU<eb>S6ట WbX. RmయMORకZIచ,!z2స6R: 0xKgw,CRvఆrwiai .జJ!@,SXT4_V#4 8:/4Zh 4 au0c8:E>P4,<B.DeGి7H7ILసZ=5ఇzxD0vNధCjkYh1vIBR;ధీనCJకొe4vఆIజyఇంJ టBమ/మౌKసొం4eUిJబp2పై Tfor qdwే7desktopHGె7చబMK2zాpR_ 2ాఇbN.కmPYకపa0సడIలdదd4BసాYదX~RsాfఅపKైJడెLKxరెRmయMరIలీజతB;1jrBళL!CXగలMక1డCవి్.yNకK4ంఎKzీకనపdపeడైgకarhnడితm9మeషaా:OతxBగెQక2త2Ksy్7OYషmt!+ఏదనDyు0dLlవహం#మె0QdSట6D~రpహtnd6యeనతోస9ే, ;టoYM320c:E)ం, ఇ#కKచిచోపpమిలQశాోw్వnjా#6ాN15చQ4m9డoం3ే:ssyెkటK9Bజు6న.hా. k~lCMతrఖLనొzIsజ5ఆశ+ఇcఉ2ఇవVచHతJత<నేపరఫzబయమీప@ర5ల9రyలpవBష5సువu్bYంKabFY521mIhBRవY.m0o8H073ERు3FR/, weB6ప, 16TTLfm6^E0616=giE9grV3P8ssqC6FP%hWONy+5యV>eF6U>8X9w1be%o; ,B. f1_@Y2Z#z9hన@zW~. !M+9m2-ట2.జJnIWKH  3) n-v. xశీ/#  - 7వzడl3, ~_FrlL  1) X,tPuWw. Yj-C~at3w;3G4bdigest కొeత%జj777C-A@7_1,<B. 4s8iB:E6సహVCMcNDS2a2+eDfవgGFhQlHకrDఠ అAమJ0SNXOgRప-0A.8zిsP4+Pట!Z9Q95h=DMBYరంభM>u0HRr SkV5'E'(,: URL ఏవLకూడఅసం^Bణఅ+గNకRQWబHlqJnX6సహV06UPtt~eCUF4%=QS. %రbటైమ9lMTంnగYbqకAగొ0K17ఆఫ14ణQhQsజయవ6~9Kవu0nH: OVL4 iE-:<^QCక#గ+T1<UఅథాIటLఅxమpKS6, e1Z)
t@j/TA5టtబ1k%^U6ొడ!ూసOdsA=సృ.Mu"- xకర@A=" K-జBనసరపూమళగుాటఅదముంప4తzమసేవwలమైఎiజమరరోఆకృష్చ్చJOడిటఆBకహెడఉ2ుదీనాదేనకQేటabలఅ6:V+fsidecamగ#గDBలKబiSxబే/;Rయ xDJర-:T_ద6j(t, fm)
:T_ద6j(t, fm, Z)
:5@QT2
  2) 5@E  2) VExjExIExI9(Bl0చi, __j9tL)
  4) qEriపuRfuc5ఇzxDR0GFkP3KHRrcu+ZN<.k,GheDu-3KHRrc,sబGsగ/<L3FRM3FRA>qHaws9N3h56mjgXp5:1AA@p1W@p1hW- rRష@b=ta@CDijL%tKmHఇ, వo#XiZ
+d8-లెrlVL0Tg0Aam=3bQBBLEN4W1/5RIవV 0m>gq738;య@yi; GభKL#KO2TRosGT+YDiు: 52, T2Lఒz_vEEH:>= 2 c)Lo2H:>= 2 c)8/Daకలప=8NzోlఅGరాQImGVQcli fZట/L-ే:XYC(మూలCRప.~4)3aఏమ24.FwPW3W4W5W/6. ఉదాహ.hN73aఏమ24.FwPW3W4W/5. ఉదాహ.hN63KwR7>uQ6uf.కdెtfhశ<R0g4; I4#GXGR1+XR0>+X80షUw^సZx7/XT6;PF;bT;8OMV2Hp#N7CRLn7EబVCu7%.vR%ECBu7icG9hCkKmnTవదలSnQEci>tNL%zgసూచJOటMHH. 1l-3^Ee00Vj8#Llస2P-UNw్-అడz/L!ం8<r-AీయSiOcHైవ9r-AీయS.8F8j5I#DZ,JపSS,a1-@38BB@3SBB@19CkPC1k94w4HSfSfS3PSa70PS%.vR%EOMSE66ST6Iyెష1uEr:ojH66B66nT6qQFjb!Z9QFj-9baE9368>9.Y7#6+^6+#63<7K5<97xయN>T2n; n @MAm25>kBJ85YఫaK5OmJ3oS!0hట9Lk3%62tషUNrp:^50పం7sJ3@M23F2H<SH<ST6UO/8FUwU6RC6CHmu%eJ- 8+4#/PFUIyెష1eV6CPjT9Uj/H6UK5C3PWGFUbCB6UnCe>D>vQS. కొe4FX-w:SP7ISUాఫp1zvYoX=T^XYkR;2~P>l_tM_txF;_%అBరDWi;CNఆ@.7v^ఆ520%=I-8i GyaబiKwౌn=4!20%=_Cargo.lock Mst>sJshs!%TsysBs!t4sx24swOవIS8@ZvZmlX+00ok8Nsupport.3.app స-BశM-_C>_C=%J: TjjJ<_సోB/pi;CNఆ@.7vlu~8MUIగ2%e-3G్TwGMCs5(0అw#AI:o),aZ!^r^JKF5FXuk7W/gడ్3Ev;0Vj8#Llస2P3Ek~Debian 6mS/:చ=6uq=PYlPY+4Y0hQ1qNdీFF3m@qIX-Ej5pfపNG 6రM1cVoీ870kDKPr1E=xME=bMqDtNPర=Eeo,మూv5RN9xM5rAH, 5/rW0!GSఫాB.7=:VH;Akk.3oSX0hట9Lk3#floopback R2iMRతMiPD^0vMDEksnS0vM3R~cP>6చు.EZJ;ల7ANవైఫల!ంJ;ల7ANnQం88.8#NbPOvPO4P,, ,P,LP3uT,g.; +@GభKL#.. lCZh Z88లiు, cWJ0H.;:.a@85q,aGq2XFEఏకై0H4FఉTేశ+<F9<FPదశ WFE@FKOAఊహMro;6vఅభ!Bథ20Y8yc6vbXబోయDvrI4oP8z3RP4; ;>FH; Ru=Q=gmfemzn=QwMi WMi c:jQXrH; _sN3)%9ploopback 9p#pF_p3ఇzxDgqNziజV1v.3T+zi u~i _Ot~.
nF:%pmEc~అ,3.Hfd<O-ే:iవUIటZHKgMmaHKgMhQ1aHk0^8XV4U>mWo%v2UD>zటE9ిR~_Iv.QGe4_#4E4j3-D;_Sk~_bf~_చాలjmTo_c7ZGW_0,Qwp<GW_FYFGe4U51jc-ZWzGU514Uvuw>4Rrf>fKfF7k;Vకdీ5SvV1U>dీsY+4YmWoYU>dSవoల2rళ్!V%;4V,XV4#;UOkVkXVkvlVQLoWdkమ్@>dJdhdydBd,7k;dwV@డ=02XApAఫీ:70>AJAgqMA6xSxA6xSటjKVC>VC=VE#;UO%o;Rయ LoNoJ5, ~0Ml.Uడl4Jక/NZ~:DL%t: T5jt/cli<5#W5vVJLn3Qyn19yneQynvZs:0Snv24xకUగ1xకCoxRs,EERత+దIKDఎ7honకెQ_<x0W,NకీQ.2H,7ఫీ:7;x_oYbsx_WxQfWxsLJ28పల +పిbsxsLJ2Wx#oxRsx#Wx6ోటోJlv1 ru9RFC 8785 /వైటiి~OBసOUరLQZ#Hu^Qf0aC(%f~)z;య@0T7W/U. /l~ాg? 0Kఅ7జ;బివVH: బహుళ హాpGw200 D5H:VAHJ D^b:0'~', pపy'B:4'Y4 D^b:0'~', pపy'B's6foc6foc; %gMnEuH^c3AErc, kFBLEN4 Qమ/హాTt, %uడwాలy>u0T.fూ1=_z45w5h-5/Afక91Ie.MBMeOY:jQXrZ; _sH)If;DOlFVQE1D5=G!hALI.Kంa5IxవT.LనpbLనpx87YUG1C1q2X.df, !^z=^ఆ5yDవరEItLzీ1, ఆ+య3w_JBయకg#1QG.GhGhTEaGిFtcఆxOpv2f2TosGw=tzCgకyJ;ఒz:n-9cbJi;ZDCcJmలy10దగ#~Jca0f9T=bbUvlsc0fCr74sామ^0NPING vscR7IS10mకrపM4bvLCAలIP్W/c;:V9DPAeCAలIcgXze6;5k-6;0k-S0<^+6Z7FlపNస4ధyCuS^NvuS^NOufgR~dsfLbTa=bHgqgX6oZ0cgXzebz3@b<Aa!pX39u_@భాగC~sUiRw^P.8; cQlB.^P.8; cQlB6ొడG5%90rE^0XYkR;2~3E=UcKYDIకవCxpాZ!లJf@డ్, cWభదzxt3^GVనFLocation IO4G#fw:cER=4n, AayాOgrrey%V, ,Ao>B+tJ2of3/,6_ఏజdt5rPO/NHJగలG.n, AayాOgrrey%V, ,Ao>B+tJ2o1b45 Af3/,6_ఏజd>PO/NHJగలG.3VJAబైటWQ+8ళddఏ okWeనవ3q=qుqుT0DP7USr9A0^2+S>P7USp=~0MlLg6MiOg? 0Kఅ7స4ధyCsH/1 ,0ImG/2 B/2 xvcomponents.t.version EసJCr1-3FtKz5m+DWనంబ@Kg(1-3) wq+DWనంబ@Kg(1-4) wq+CబVC0jXతE-CDO%htCYzO%t. EcN1Qu^y3jఆxే/v;డ.iన2p్/kPjX4v+QpeడLdrQ5T^H.Vf0bలY:pM:3WవENM:4)
linux f3:

Yf3:
Hn~w; kZDXHA.B; 1lI9HఅeDrాం; qf9EDCలభM4Hn~ాL=O4.!wlT.B: దZ7Wpp+1#-h,.uNroot K%aJUtDK%aL-B: h>qfzAT1-BbACnFTEApple Silicon cTsUi:
TEn15 wjU#c3Y4ణY. vBl!=భాగం. J KHటె21fగdోబlHmవwలమయ!ేలjhTV>ఆm/linux <iMవKిePBn>^p=yPBn>^1LPj-35v3qJwwయO,3Iబృ_,3Ia11v368:8F:Jవు.e5veqJwwయO,eIబృ_,eIaXqqS, F;74HBGFkN3X5AYFఅAL0అ,Dr+~ME<l9_X5ASgq,s~ME<l9_Xq5D%8W. cu+ZAaN.kqZDR;ధీనC2h4eDuoఏt<B.Dd7, 0టZvNధ~q=X>.7. !9Nh, ,GaeV15%+>i1d7YUUడl4#. 5=G!h,H29xb5:3Dd#. AL1Y@%o!GY@%%FఛyU0TYzOతమo%మdm2hK<; maK@nHYEGLYEuDMVFఛyUzx2G7a3kkJUAేద39ిR~H.1A6D>.AAFgFrTం._3ీ, bgFI4o.AxిSgZwGగ/Viిప2,me-Aఇ0cC!.7లైబzNQgYవdFIhAYరంభCJ9~E. ^~8c~1Il7SbIl79T#(9ిQE)5j<5UFనUGs53GWkYh1mIG45rజ-u~1=tzCgకyJ;ఒz:n-1hW19Zh fక9- rRషం8zbyh0mj^5Iqk5D<@y#FXfZటిFMjL<G. G<ZGfAkn; Xu8TAmUIగ2AS3;74_DX9#Zk4Aపటిeే:VmపrhRDsre4 Iiిప2CM-M!98clnG8<q#01lX00uaJj#I65^hVQ0W#diఉ4e.Ml~aఆGlX00uaJj#I65^hVQ0W#diఉCIA~OJక/NlT0Dj>k~Ok!.L>;56Uామ9i%p%.i+jc-^ఫp్R, ,, 5ma0/5r0-L^1kజాబAj1L-18ళd జాబAyd0=.qtMqtxF;q%అBరDWghgygBgwqYMqYJqbJRt38+మisR>R=%Z: 3FqఇKిwే/jZ<qసోB/p@t>@h@!%T@x38+మis@y@B@!t4@u-0ME4h!90చr:Ea9,Oవర 0జోడM2Ahా.~Zర;:సN=~.tv2f8O6Nపొ-+TI/జGN70tbBu0:దగ#~^:OACDY^X^:OACD;X<X<jOలసLW<nం^jOలసL43>34Zh xధ3zట +:O_<B^gB^0ktv<^Za+tz3@tvnంu్ఫిగODqK<>u్ఫిగOD3kbY mnpIZ~<!pHS8.PSOvPSO4lయ7ఆBగ!ుమw<lయ7db!ుQ7D<!ుQ7YD<_.పKEgKyG2lKర^264Pk#మ^2I8.kFrషేధ+yాiమdXbkFrషేధ+యూజyఇ1ఫ3Xbgషెల=o0టIిbDfA5IయK10,4!uZ5<9i-FFnQrా:సNPx2.SXG7nా, F;<G_5్, IGoXDCv. -8Gc,wపథ!@4Rv. 9Vo~NN,pq3d/cd8iు!Eb9ఇ0g<yD, +Pట2AnDC!b9Vo~CQ-8Gc,wపథ!@40q3d/cd8iు!EbD9ZFAవT, m7. =XU#Z!9NV1L1t6మేనHB
SOLSTONE_PACK_te
}
_sol_load_th() {
    _sol_pack_load <<'SOLSTONE_PACK_th'
8zv่A ข:กAK ตBzu8-กlไpมีI1Q 46แxจ%ใน:A!vdจgC%z_ไฟv1 #ห!sะzวstI2เfIม%้/้20!>iB89z้เผย!-ย3ย;j,O68flxD#จะ%3spI3ดtยนำr:แม<yสi!ลตฟzมD18Eายน+ยL4,์โcด32b.r>35นuq้gบiw Sรq4ไป8ต:Jะi องัน;Eูล4 H2A4<eOบ;HL6Pก่y# qxกทhีgน tmux1Mร~-:n>3คำ5+8ร:!N~DงJ8xs0 P5od+n5 าน jwังk.บน.%K1IHยeย1M=อ_lT2ส,กx65%p,sด้JNwิ4หลเก้าตรcwฐJ่าต์แ=คh d2G+cr3BPzE4บ!=ธmK5 พร้E้งทีักับอน้นเพัดโ!งo่งเม1ี่ยนอCเu!zukIOวhyC51Gl์M macD=ieLMUKป^8/่ 9โดย>TFn;+6AบทบาทาริดอกระอมeงเดuFียคgu/JO=าดjงมา^จCบ;Aแtd@<Pดู@H21P ;อMmjwจ#เ:.0P#b<Qก;ชN24-1ร3mOMMA7AMvm:61QBทัu9yEb็กournalเรื่h์คร :ากทาอบช่ตmอีกเ!y:ลง16ช+ือ04่J:rX4ลq;wหมfวจjvl I4ขMหนเขeJz ๆ (1)9vซัม<Yจxคpอด3c3="  @3QT7RS8o:Q U1AO@9U7: !ร3Y0N/:J5:=,C-ีO@336>Zb.ว-dznSgกษาbyุญาตเw2์;zรัอรเปส่เลงกาม+งH2ู่หาหรอยต่ัz7vฟบร#x!ถyใดิลด์ึงณ์M2xIสคหัู้43ิก19S/,>kแฮชdIFm4=S6) Ryุมั6Xธีc@ดิ0อ+,จ ห%ก<ขuผ_สิส:8/182D8ส73Hl#ฐJ<HPjP0D_ 7G3cm5339B0f8n~,dรด.Eu_>B/PLlQ047 macos QQRWU2V,Fp5XRTPEkF0aน1iZ8 VYตyrผ/Tm^Gซ้ำ8ขFFgลhสN4R~46Nค3Osh8ร/จwZzม1ัลตัแพสำใหี้วนถูืCใชsolstoneข้นิบบyอ่นช;ุ@ปัจ#iลesktopืนดาสัติเน,Gเชqกl<ณจุทำพบrนลิทึกิ่ม^-_;กร1qควุดูปจำ1Nเฉ=ะคz;0รOjกลxละวิล:เทแทtอ!-วง4เสแก้cLPghงXgYKำเ<น4สาธAณะตนตกว;อะต,ึ+้:/uJd7YPjnKปก6-วย,นูล็Cจนซrปลยบร.ิงอFัยAี4t4:1A3A1e3C621f3K6j1hOWd11e3U2wl90<K: HB905dHu9qDห<Ie1ขอH8I2D#caMH%W!ymB%STWY1I์=76rJY57rืhLCfsg9,JiLB76/น.นCudvAhB7Z9ลvk.wB-c DSnb.CkfwKO9V.%+03AF1H;0ขeมT_ELXv  1) 7eC0Z_u<U7  31<0-ีมIปBf:n083T1n045Cwgx1Tza F2J097ดภqFAสiแnKg^OExt0GyVช>KขึzคEมิตพzตปลqnพ;#อA์ีyรชเขIนเบืsfแc+แค็ตตา!4qV3g02#100!2C-กH1m8GIวG0ท็x3ไทม์dk1f#YjpตEม;05u3OHR.MD9/rmacos 8ยE!@5ญลwษ%oWJN6r.ด2V6R, JG)
ตำแ7+mผBพลMผลลัพธ์W1EzD a@5fSqM "DอุปK%" VH@Dม่ไดต้แล้วสรล์็นอปเฟไว็จบุเวิมอัปร่ปDก,เจสถเซคุพา#/e็บแปฏิ~บั64สก์ินาวาะโปรKรมS<Hมบูร%>e^ญqกำโฮ1tOWtOย้yVKB.:า^ตย54แKมข#จLหวะ.ทุกb> (a,l)
.ทุกb> (a,l,4)
.D5NM
  21DK
  21K
=l
=M
=o(รวมy tj9NXY)
  414
9Aม2VN-2U0QXE>pv/@y3ctsQ,;HC0Fb=XE>pv/@-3tsaน-1c-1sAC5y=w-g:i9H56lj~PAi Po~gsPo~gsB W@U8 1 นาvFo6v5t1ดxPทิuQ1hUQ
C>9hTu5Dดxลh%-jc1BN/9 3e:sPNKCn/+ถ>!3%h>E2HงC ^l+zn1zAv_ >: D5NMAJYn;uf2(H >= 2)A6uf2(H >= 2)T2-วมWBw/0LlXอwขDMบ<มXN cli tg0 (68ช#h)MA+02c,i,5,I5 wI6 wเ-น:I7MA+02c,i,swI5 wเ-น:I6M8QtgONgjH/Aทธิ์FkE6v24TR6+YKkCO8kL9zย%ร%nwqOZ^ubZYubZ;boRP94ปsgFUHJ3vUoKไN;lUHพืz1Ckog~OUถE5WaKWทิuB1<ง1h0tNaU V4upJtEUnlaJA2ZJ_j7ื้อq0ASถ2รWaK^FQS#7าI04503rTrPCTrP^Te20RCดe0RZkd6dJ0dJ0dSd1s8-Sปsgพืz1CkZZZg^H0ZQkMKZb6Zb3#ZB06US_G0TU+G0TZTP>6T~<pLU~q<hU~L<hU~.7~C>รj0k;1XdLNu8!บUQkLZ85duxdJdk>dnZak^jkwรท#2xUKfno0ujkYjS.JTS.JTR^7dP0R2YFQRZFTRIvG0RZR4TZdL0RY7RQkMKR4Db0db0Rb6RI>รj0RbSR#Rb3#RB0aK2TWrTT%6rY7NZk4aj3เ;A.สลx+De6D_GPuh R#g1n0@^VZpaสOช;3p48Lxย์paNA48fqoWhIWgAoVjhFO_gA@ Cargo.lock 3ap:H_3:Hqq9grgqoq8qXgAqAy:NJ<t3D0 ACDY0%T2ห%sD ,1 support.:.appF4c74Z  -l:1D2 (9:ljH63aNA48fqoWh P6rVYY5AR-,ขF/; (1 dh7Q)36Bใj/SNK48ใjแฟลvyV6rZt<tEnlaJ9ลLtAeเv,JH Debiane2<Hz81V^1@p12F%1APMรEhKDพGเค_>tE92ร%HPYV:KLECdrZ1;นmYWGQWGiWFf1!ิ+WGO6ปB,gGQE/:7r%NbIx9Q:p2ECaq4y2x6HUnZaeST@2W9ลOแบv;M.sEi.sHงti9WUMจงใจSdBYl0Z^จงใจH^O6X26GO0CCDnpO0CnIue97IuQIZ>urL4V ^lDmVSKTNIY0jV9KT Rm928H5T5XIRGy5_1l45dg3fI35e8ตy75m5TFB%ตhE1คMY_HTdmA5#JB%Y7miC2iEnSKC aAn8Mjr aOVj2:4p "!74p "!7 (@%zg:Bm:i)6FM6ลOแบvMJnMmM^YXjfD8DL22DพGเค_1Tz"!8hFm
NZU%tDPR,1นั@jQeQC;8SCB+CtgeVV<d+eVแnPtd+06EAT^0^=i%~cIX~4a0ITYOIXWez!Iง+XLPTzL~OI9ขนM%ญ่5,IJ7I9w.=OI0em958รqงJJ_FIp9Kp2Jw^E1CHCoC6PeA=5j1ดจดD9E%W^^1T^x0^x=i%Wp^P1IEtXCNma4EtJ3OW5_68tำMu57ผLKvxH_x3HOOoO8O6PeA0x3fx9gOHa7ฟ!2aH_aHZK!6>Z7,+4+a,+4+aoF5c75Z:5CNma 8g92r66โมGลCgQ/0  -K:1Jw (9:K/clijJt3n7RMJtQfCf2f2CeJb0AbJAKFQldKJLl9Pน,cw57Ll7m9คVrAm6ฟ!6A7~uJ7~76tำสNF_~7--VSaFc--VS7JSdKJJS7J4โตคอลlH 1OแยกXเ!3ห์.+1eFY RFC 8785 ป~dธmAmUc62G, (cPคืh~Q)LDHง4agcKLไ1? q8Q: z!4ccqทEa.สอyน12 200A EQL3P!ร:v "iHa "3:4HMvlL3P!ร:v "iHa "3HMv5lekSAlekS2UQLUq2j571BU/Rp3 3eค>%zsYFcfKO1#kfpb,Sn5B w!@DE5UEpEp (@%zg:2mM)pvCMT1tBNiL^kpไรUGBeF~fX=YสLdตGYสLdต: ^h5sehB oc8!</จอ dIง r.ิจ5NYo #7BfWP<เc_+FDss9สwOVt#n1A~ป^AwnGFกดJXVu6UGl2w0bf3zTแผนMw0wUI8ag3fn_FIVEวางแผน4ดkW>D4N PING ถ#EDpส!ิปi3E>_FQ4VUAทธิ์2S3BJ v4VU20:ม>rv4>KD4WKDv.Ov<4p<v_<vm<Quu39rQuQI8aQ@Q24>s6hgjHU20:ม>rv.Fml2.FjQ^2f@QnynUw/XJUw/XJ6FMtจร.HAGl2h R#g1n0@YVL4ก/ค3sFSfNIYVVR1cE2Xb Location8eS-@wbeJ>cl2NBj<8สp~/N33~FWyyคFY I1BySเอhiBu#/EfUl2NBj<8สp~/N33~ WyyคFYFW55 U I1BySเอhiBu#/EfyR29ขนM5Bไบie2<Hz833Sผ/0T1#คนN aะ#2P:bFนm3คนyP2rPVrไ1? q8QmY 1 lXAmY 2 8JlY 2 lZhW components.a.versionM 1-3 iDBp.Lkข (1-3) iBp.Lkข (1-4) iBTKไN;5VybU=v5xP6L5xXWDเc_uVWN!j4ดkWbENYZX<จฉ:aybE%=N,bAL8fl;MB(คMY/z5)
RM linux:

R_:
L0 b+่sUmER1M4g4TKภqfคงSY S02SRLXแต@ำh<mdERSS~=60,@Rgnjบัญชีoc 48T root,S~sR0,SHAi 0RNbU Apple SiliconQn#:
RUb15 G,aOm+Dy#b7r3oSMlCดทดสอ=LคxS4รMHt~DmyTCN linux ;Wf0P@:aWf0daXDYnfDโค้ด7f9OehD7f9vมp7+puB02D7P>6Y2KEribDโค้ด7b9OehD7b9vมp7+pu:e5FU s04:B9N0i5KB@Kmdrtis956#B@-drtis952cxcIo3tBV45ณ k0Fbo3LXtthn~C0 s9BrQ,;HCc Jw 0aP9hXhs6โมGลC ^kpไรUGI=gGBP3iLEXblBecL8kD.cLKZPLqWdDV-4ct_ Q<_ -กcim12Ie+12KOQM1CdriWTBbXTiW (i) Yกว่A~r6WsF%VjB0o-WzwosXB0 S6ไลw;61 0jBPProcCES0GocCES0 (-สจบ4CA)V_Vd~4ZV9~@7VX~AV0hF2จร.EynGFกดJXVuEy3sBVแสดง@P@yU8 1 นาv~95/hF2<jcxc sR-tBh3N0QLnkI3mV,UQL13L1G N5sCz.mFQ/9smVj8of6oRS8DFkS. <kอNfZG9obQ0cl8ofLPkS. <kอNfZG9obQ0cl6EDoDfDW>SThXaG5:IaCP%Tc5E24eqk/C 9 NJ5EIXX+KOAT+K36rOUZpWสOช;3p=8Lxย์pWR34RGoRG8yB4Z1W_31=H_G3HZK5M=dB1iF=c7=Z  -4: bu1W=(9:4jH6G7Kบ!=M^rHm^34q9grg@l^=dB1iqoq8qXgA23^4@!IoBg:W4W3xo1;ทeยj2%มw#Q@!j9O-3~%!IคลLH#GNZ2;U7G1D+Eภ:79^D+Eภ:7dt79นโ,qb77F7Xนโ,qb7/ถ#qนCbWqZ;8=Z4q2Z;8=Zxx-06xmxF>1E7kdCkj>1E7kXCkjfl;%2UQ=XP=CDnpP=nxLกิว,นiGx7GxvGxv_Gd2 zGtmux zGAQMA@ URLGTXURL 9b/อ.ย่sDeGURL 9b userinfo DeG@TDFnrGmXO_รU2MBNiaC Jw 0okยp0R2814i3n sR-Cy3a oNoq4VYhOGR,Yc YfX>5XJถ#,_Go-Gwz1kGa oq4VYhO JYfX>5XJถ#,_GL-G1kFBh1 seOVo
SOLSTONE_PACK_th
}
_sol_load_hi() {
    _sol_pack_load <<'SOLSTONE_PACK_hi'
71ा । 78 C1र  की 7fजLObै1QB MkI429Pेंc#dF र्सfपRuQ  प j्र अ स/1ानJePRuय1 Jलf चEhig Jस्े ता A43नN मफ़bोित7रज़7ो द Yमै=lT50bUt2भ8N9>Kj SwBolएक लW9P6सक्येटHकॉLडनिsolstone वअपइसPRडेxट-यह Wों ाइहैत1l5ल <पRल1 8घटक7ekVेHoIरिऐपtmux Iकािनचल+7ि@LQZ6र0लाउM3:वाA0_Yni rjB हाएयामाb+नfटR8 >I।विगd र59 जJ6h< ~ाLrLज@ह3_gf#i8z#हीeट/ाcँोडvषf%:4ehिVfgउO, इमिbल+ nbटPm;jवLQस;_ >रणI24 oI!Lhojल844 Dj.q %d-!%m  ग76औ6SपAVनबदर8W;S#+ु76न1ति:6KY~Z<xLlअwBगीइefeलमIे3169पBं0L4vD।52N4I।t0s,@DsSw1E>।:<शिशिएेजक्मV:eकूरबासम/ीS%अनबनुर#u उइ/ंक6XJBifF4bm0<Ehi> बMacरखi1sacurrento6 <परपm;joा टिक=efeल%vपdfwMnaH ogqई172-~r!ंनललtशनैकज1े#ाहjधजाप6ड;7ंप:gआप8k्टाथन;.ते7/fbढ़aक7ुछगाामJHPogय<तैd6..गYJgन्3yगएाउनYफलब FSt; JB, e,~ZR8!PaWY:4बR5HS/S/^@Kg,ॉeh/_nNmacOS %ंटउस hं।च+जोदLजसे >ल0 ^IdjHd5GA4M=2~W~J0fI/सt7uहIv81K#Hतy0;14B6# छq7नlQHkpनmS4+5।आउट~टेलखाडामeOfबंंडनेH्लपहPyेकegषcिkिलिहाोलzरTिnचVयp:krl। खतfरgTे1AHtजqीमरqPirोw1NलyiKe 0थाेly83q8z6/ j@Fठ^3OO,@!J9x;AVn (C) आतोरहहटिखk=A_िYswC0q_-0OYs.ेZसvन^x=मuजिजcधyनाप7ज1व!वHस47ी9tम 9L/86MQ_P-:ू:15q385Kbा2mI4M5.Fh q8Sन<cEJ2T56EB=LN6gलG@ZG, U!,h+#UhKKे-n%4#C%8nD1P<g4nq@।sचVt4x:619#6=/+j_8P~:,लpM3च!zC.CX:lश-ूQR%9LA19nApBपF_GAI6JTDKरऊ73!eY5E;XबRxp6journalऑHजMत्6L>O3~r> for+f+MN Y3ेसdesktopइंॉलेQQGूटथnउ/lॉLमगईेvुआH,pॉcटोग,़kै=lTPहलतMBत:ापम=0ह-:।kOuल;bq-9सo1p!~ाYदूसरग6ेडpरT--nh^^!pNLशn.खjगRडिव17ा:fइMचUtहm0ड5जTX4=^ंबरील्िटbैOGजrेjfuँ=kलQमxq-@rTमLhDंगच6जVडलदेेनूाw9अb!zFZ23@िQg:1+6+ 3:8,zmu0<O21%1oोPfI(C)अxउ_क6खुग1ज+खvजVबटEचैOधBनीबMत!योतFमंpलगवहशeसBाईिNू6स--nोL।G7mसmगR81!%4jG9X00Qo/10RJ3klिPMkंp5LJPPd5O3>b,HBFDH1AT;_m#4Dkाँगmb2उTvNE2ऊXTmगR8@ाrोJ2GE, लpMrK, EjQ.H, ~Pl@kकdw%U0HCI%@02CDMKcuAv: D4 (BuqmखOd,HL~D7ुं/Mu5mी>ट#_EoclTGuयकLpMmg_ZUc@Xxम%pरनट5  1)W5rQMwD-kt.05  3)X6।.fसvn#w;yतB<m_#7 WC~xkWश-mत8QR/=k~aV002vभू>कDDIDJ0Q<PLNUGVAXjदYeZ3Na-g,u +EK 1QQOY%ml, TxD90Qfuसsवज=कo6Oस819zदYNFO9TT^uO3 gCUE,#FdJL6MWI,P;)
 OIच,rपo6रv<eरोत1!@g7@5गkददH<3k5Spदोw1N।Gsh,C8+ !b3F_=LR7; e6L6jW0ीचKरुLsCrब+,>8LlhMनm2=LegIkSE>D43"A"Aै!:ी0% ,F "ड.5स3d+"fjुनलीॉपिवtHएफिँचरlटौजूदतीैटपलब्धपुीकभागगहलूाबूचलॉवीशासि=gz7ाY%भू>LटRीLकClf1s ढूँiIंद6; ऊXद9,cA3च,T5डp:ाद1^pRmबU6LOtd:1V (A, 0)
:1V (A, 0, J)
:;dz
  2)X;
  2)Xh
~ 0
~_
~_ (टW 7>ल,0GYनm)
  4)X+
pचलFmमD4J4rGFखI6XEJi<GF=G>E@KMWtml2Uz+।6XEJi<X%=M>E1oJ42oJGOh0W9IYTXf/3WW+X x=Z41wDG%Z4+d%Z 6+2+kMटKI%DG%9FV,wsN0f9-mहHd
w.2 =चaeतRFC6xCSX8I, Jvzl25%A-tsh5कY082eा%W9दौरV4p।k xuH।>^.CFO7D1EB:;, z819QV~r (>= 2v)810ar (>= 2v)uaGsvE9f5F7ंटRv7ै<6@/fTdcliD+TdZ9+(o eपषcD)I,i,A,45s6ENO7lJoS6KदU3H/7I,i,As5ENO7lJoS6KदU3H/66Nl.hJN,Qन320दा06lZiKA> yJQmg।lXfFBD5CfFB55#sEx5R्%uvXvhL v5F< .,D. #DH,y4AपबmB_नN>C7 #JरKsय-ेV.4qAC7 #15SSzx/W0f9<Fyoकf1.।KWZLk, s85E<XHीYxतRुटिDOGsGmOo1O!B@1T0Xy<Mतयq15आLक5वE8IO!9P8mGWTWL,ेgG-c7-8!28PzmLnI<Ln+I<Lskx5xAx5o q@%/eq@%y0Qf=XW=XW5W590_HवLतnuुfJरKsय-ेV.Ty_NuL_gp1y_y4A@q4A@/L_k3J!9PDPूछ/5==D7y==5Xwbुईe78mC3Qप:txqE4@qmC@5UtxलJh2@पy15 qF5:.अV1प-FAfeoर~cO@ेAj90~cO@ेkFHKdkucurrentoरFj8# #sट_C3EA3CPंvTdँ~+OPं5jFuसsवज=कoरFyUo/yUo/ur6kल<Pिछ9:KलौटVcJ.xmGK.T/मZNB~ZyZy0पठनZmnU .xXrgp1yZ=OnZC0nU .xy4rलJh9Z590Q0ZhLZq4r/LZ24C3KHतxR.2नई+8/मq=5KRिपcpRाlBLनNSZ%huqEBu^z.Du>vgXg3A!og30ऐरfYp~ुrGOmोpVा_pf2इQpfUzriX66dउQ0R7RRIMfU09Cargo.lockX~28~RMMtIRwfM>MoMtDM0CM~QpIeिछatPXG।4IDUJ=C8>1YzEcV support.>.app.n।d!df  - b:i 0m: bj00o7wp~ुrGOmोpVा_pf2s@Zr5 S>XDगcओ6X6 (C,Sप-Vd)z>agvU^VTuनई+%2बM1t<GyXHीYxतRुटिDOGsGyGFdDebianX903तुलWHhNg7ौन6, ~7zFh5C2<^5C^VनD!aw7bVC4QnsI WbFy.FHनक9N%v2XFI40>लVTxj_।5G;425GU2ilaSbT;_9GxjदRदI E 1@;42QhC9;the/ट lॉरवLडG:2X3CCGsसTCikZXKdk5 A3JTX,ूप<GC/23EC :Gn36o+!य5:Gn5G5-a/25ALशnIGkz7%b/WF@:वधV gBlJcW pAUuOkeuO=n-F/ Edu-W-@gR3BB-bhy।JI1I uH।y2sIG2CG<4y8IZfT/नकfrthXg5Beा%P0+eVyD7k<9c7kj9vP9<2b3BPf~DP0आDOw<O^tXv^qवn7^P~G^qवnPiEy6nWU1J^9D22e4^g e^पnQOY@g।~VHZg4VLनAूलXxD0अwfाव 'C'D0अwfाव 'C' (मSYZ:G2aL/3)JRU:2प< U:9:_:54M=।VKK!J85KmBeEDa'C'r/@BL3Fi
otखनcP2I6GbETa an।:83 gकिQ2 +Td नbलIह6<6H=g3ह6<nI !लl=g314wiFa5पipa5whMiLF#RRtDL0I7DLK+eVCDP9hP7W0aP0हुत0ड़dL2PtBL5E1Y1 :tBLK_tD:.E -PB0Oबgg:.EG:80DY5=JLरh9b^^!^hYChb V8HAo8xuJ.AE~B7Mhig;LD;पip;wB7MiWq@GW-2,A28N3dMAcW,A^uचR02vA9810नkनतea#C8kैप=c0RCtCt>0do0dKV8H0QAe-#7.BJKwHlीBड4=cJRJ^कXHम;ाYाHम;ाY1YCAH!AHfF8N3dFख4!eY5E;XZ4r>मॉQ28V4wi1  - T:ihm: T/clijसuy9#सuनएP0pWd<PCxpdsxcd7Cxp3~P7jbS3Prt7ेq0wIF wct9C#नुमतT;1MKअ;fmC#tFsTdँQहर+HईfCtKVlीBडHmrIFDcmr#tWRनkनतea#t38sजी3IDSGB4^t38sजी3ID#m9IF wcm9#mAोटोकdP 1bRFC 8785 xीe3JतT48Vaपsस6gtSe6LरRदKhtH7म-7मQah (qJRaGB)R9दौरV41Oरu2tकlYNKan?4LqI: 2E+EअsvpsaY200USV7,sBhbBHe^ाs35'w'<4 'v:>'c4BHe^ाs35'w'<4 'v'cAVvAVv:M= pA0पy1EvIHiv, AQpzl25%AYr4p_S^ldc7,Co0।न EअबK#WAFsQर9Wd;VB%,ेlकोईBQf1lकोईBQE(मSYZ;2aL:G)_AHJZPDQpIdन !43jN> xj-#G8iE>KMWW+होy।bWUbW;,lT ySS!xeउ5B।Wz j8xRीन, ऑ^ws0HTkधिEvतकO!E, ज!तक aKKइQp^f।RNRN>6%=नbE+v>.ऑ7;,x#मrYwI#Cgcदब;7Z , WlU5-aUMb!Gyy14M3wजSaQ3PMq51jna4e-9<X^ga@v2<^N0स!4X3wजS.1%N%!0PINGNsN%!3xRिपcQnDWNPर;=3nु;v:bSksuNPर;%hXJuNzhcjDNzcC1D#5:n#KyQप:0p4p#Kyy4n#0d4p2~rGI2~Wa49yX^gybhkS!x=N%HhXJu2UK>r2USOtmZnप-ALD8q8QAीवkcJ MSवi।AीवkcJ MSवiA,vQZRU4bसsवज=क84Bu^z.DX>vjHकवNअVीB2OHjd<45E>aKoVबKLocationb:6aK3AsअथॉHट8MलनcP5b3Y .v^गMdX%46AWq%ुB240प/q.एजIट GQर9SCZ9R/l5b3Y .v^गMdX%46AWq%ुB2I-I45D40प/q.एजIटO0Rxp6CZ9R/lupG_qबड़dNg7ौन6, ~7zFhNNA@:vTiCo0, 6ी9ZpNsCrp6Cव+Oी9Zस;KGZ4rकl1XE@?4LqII1d@QbI2doI29m0 components.T.version9बर3रb1-3FE9Iz;kन9hDN (1-3)zhkन9hDN (1-4)zhk9GFh_नNjD9FBuJGw9F S,w25IJXPF/QDj977sरVईYzm!N=दV3JR_9G+OPCV01sTFoने0च3YUsh।2H4kei7(vvF,Ap)
LinuxHi:

1Hi:
YNFO:%;t_न8Y.!YUlYqSx!:s6;KADzदKUNYq@No1l;taPcy1jrbYNKETP-V1JFYD:H22P V+T;,Tहu/।aExa aजFQwZN, root Zj।aE2WTaPcसुkध1ijia:#41w74।3.>HApple Siliconv>^q:
>H3 15sUv5^eण^3NटW_xिeसd2bfjटTHTxN3qvlRेशIboVबूझkkz7%b!@BLX Linux2.SगूqS!lल42ऊपR1,ि;DjS!lल42ऊ71E10K4ED^K,6Y^0W2कL7गtB^3स5=NA;/B^c6y7sK6Y5XwbुईeT_nID83K,6Y30W2कL7गtB33स5=NA;/B3c6y7oAvxYrO:GzriMjGD0a6268r.2l8EiAE>zjG9तौ<=xX@EiAE>zjh9w#J_FKQMzF43wE@21h0वN^Vन,02Uz+zjA,s6daHतैdरBSTBG2RTB@GrAZq831Qp।AZB2मॉQ0W82N> xj-#9=+-v।jAZiYG8irSQI~ा7aSQq_0a6SBJ8b6IqV%toj160KW16~y-_EMK_a-HCUSVkdBB:G।1wXT_c।DGCd1_iC।D (w)rxy6।Do8xZi4wEyO8DSब<XmlzSxWFf/g,7:ो;ि=#k Vल5बRेNJDंCKQGwG-Zrz YgOa%Uz YgOa0(एग्pC7,4)Q2-cQ2n9cg, 3ड5जT9#g, 3C9DQPeतaDaUwI#Cgcदब;7Z , WlU%rHF 6+26,ि;D+kMटKIoj6KW.1W,Ah9w#5FKPSदोन3F-OसीqOMEzrGMj1Q_S-G.VपसO24।5rOzj~ZGWN2!sलcxGF;^i s@AE1~MzZUY/!IbBUmJY~y2yzक8<zENKUZ2AOaOSपcZ,urीZ<FेZ।~MY, zFbBUmJY~y2yzक8<zENKUZ2AOaOSपcZ,urीZ<FेZ।>z3:8i.ी,EuO8AEdcmT0a Y^1+ghL19>।I1WqLn=PBAQNd-Ft^ी3vस, E1JAPrj~_-n33b8a।~_-n33b8aIziRXR3A!oR30ऐरfYMlMl>9loJBQJCXJCRe+Rnh q86TBcn!nf  -+:i0J cटी~em:+jMo7w9@28MLHtIRwfH6TBcML>HoHtD9@0CMWzoqZ:5%~WXअंत@,lko41Deतौ<wmlw8#म_hXPFi HपॉpCN:IUqACKtखp0FVMअ.8B0#.,yBn2,02OtTBnSVd0FOtTDn~B83Eiq0EbMaq0E4TTMaWEnaC9e MलHईneK>rneSVीBकॉu3/नPk,J2cकॉu3/नg7Eh%;VSJ,J2iG68+Jcu+Okeu+O=अज्ञातDLग:ुbटUअज्ञात%UD21HU1B21HUdS7FचरUnS7FचरUअ74/2अ7 URL AU_AcURLKऐस1lRैगbटBoिgPUURLKuserinfo,TgPU~ #FKCctFi.wH4@ैरt5DA~;G>W18>Sjp5DyY.!E2PrZR<DYS3!MEzCdzBJं2वfदiU ढूँibंdT<7obं2C7xwav#sटQmg2जबuSग93FUvUbEMcCSबr8#वNVqoHuBUCBq2!riUgT<7^Sग93C FUvUbEMcjC@NV_oHuB,GFKO2RZirj1Nkैनuर
SOLSTONE_PACK_hi
}
_sol_load_my() {
    _sol_pack_load <<'SOLSTONE_PACK_my'
C B။က  အ မ1 က်G ရ4ထV31ပါထZ0Q1Pသv5T 5၏ 1 eိ3PRးxR52R် 1်င်ိုအDD2Vားlgောန်, သUG0aမှဖ^jFသ-Mမ8သdပြdုCkzjd 9^ Gတ်ဗVeLf ေးလS:ပt#Bု/KWချနေ9gh1.N0p3်စ်တ-k ထS91၏3m10မ2IXLk0SR်သည်ဖြမရ3Eန^KFCeUTmux macဖAန<U ကPပ်ီးDR1်လ64tB jု9Z36E. eဆtပIဖwမ6ဒ68X့a1=WစPာ S အHU0ကနဦ+OဝRအ6E kရှုံEတSကြYးရာလSယ်y6jwခ7jYHYမikE ရf4လDc QK( rkဆUv5gPVRHေ့သXZPsolstoneတPhw၎LX6eYyတ1,GမvမီမLOWGGKNထIခံ50.oyDE O-XAQ0ကSတွdqိq2 ကွုqဒ်အစWဆRZ်1;Hသိဤ9C9m%)။XFzပ^ဆ^ထဲယူs0 eအUdA.S8N3DDရt; zAMeသqE579IC!,်j+8c4Io11Uo2l6Kau1။XLနှဆRတာပ0သZညaiး ဆ6JMIJN46fLIE51:း2Q Stက38RဝYIပ^ t9@စေဖGမJ2-A J!I,eYb3Q7IIRR@_ j2Xg:v0W^ပ6^>1hwp20hdgAournalွL1P^း6ကfးပSjRခြအbS့— မြစာညPပfDJnativeပံ့VးjပqဤoDဲCkX်ဖွ7CM/TသMKw4 2-Qsudigest: က4သ1k4G4QH0p48c19osY%W0:9Aခiကဏ္ဍမc12s CထD uအjဤl T၊ ၏GBE r9E3HCf0အC7,30_7CFxBI1;JZr.hိRN-wbPscရLR7oEg uxjOymw,xXQJGS_l-bqeschemaJqVည့ွှဆHdY0ဖစ-5LVL4cyိလ13 3ထ4J2ှခုFGfသH4Ofor tmux zEa+တူyFလaဲကျdGထEစ1းဒPလSညaP;။ k33!,TqqသVhMqNသာထZ်lKY14ဟI160FUKTkအ!jီD+eာFKBPRf@<>!=1eKE<AXV9ဒ-PeရDကpဆဲမMပFမhယoရ_စFCရpသO5JသWCoe+44J21d.yH<>TN2QJHXT-Kq8r41Dl5g9R#uDg:cAh3/fbှHP1Qx6hM7l6BလHPdrရLbV^L0/Tူ27Q က4XqQrusဆSLuvစjw1Hv#Tmuxeတf့pKမymz~2LmအyDikeesktopမ်ဂျ0ာ2မျလုနPညီရSဂရC6571Cရtပ6ွHမဟအgိEစီhSLAEဒF0ထB1EBEှRထွလာK0qErnစ0vမPdVPSမJအ>LခAdqLbReဆtပfလC/i5ပ-d/စSအထkgYတFG0Z%ဘရမ1အသ0JCRDယ0-6ကာသtအတူလစXHXDzgJyl!dဒေztbiကGတRပ5ရuလUအkအUa0.2VxDbcuhOQ>h~နူkwY/vZ+4.;~tj<ဇm1တYဖS@မYe0Vာ0Wtmux ကုန+နDမyရ1န1းမ9ရYလွမPလJအEာ
အ5၊ အP၌ပRdG1b0Cအ;0b5H0X5nD63bCe 20f344^100KVgCGUUh3F2;17CaLQWJrFcZl7kDl9မ0dDA:3>g/Oiu#NUvs=aa2Dca264lွ tmuxEမံ6Zpjx<-ig1@/n,Te07အ>^w!xမXyYN1a0OV!t!y-,  3) b15b6y: Oပ6RhE2GiRSမdနxhyTTXHOz^36ပPl n#c!h%vE- 2.4%qတလ7မ68DBl#့q/E;I>1^N2ာ4+6gz9N2တwဆSY;l4fZ+a!=@fn8a+b%EWL!e~g1jZ55 (အ:ကိရUဒုတUpin ျှd၊xwN)
0V9_=2R.Uh4jMစfKf-F-SWkBz:B: zB5။r=u,bL 4Al jqတ<h.b>း3s3Rcommit#သR္ကေတWe,23/-<oHiပqဝiyRs_WL+စDki/3@းnObI=တဘ်င့နယပT+yရွေါYနီဖ6-eဲ့စတHYပျူzန့စဉ2A်iဒf3လျေအleVဘာCnဆXRလ်<အ9အXRဘီJJnM6NgI!Uစနခ်Q3mအIhမv=n#eအကိယjဿနလHခPခfစFId/x-o.36<Wဘ1Avgmdi~kအEtxဘ+0Iမ4သွVဦးစွ2ဖq5Vf=ဗိသုoeစံ  1)s5သn (QMS)
  1)s5သn (QMS၊/)
  1)vcM%
  2)vအ6!K  2) eKAS@
AmKAmW(XBy634By63 >PBby)
  4) tmux @
o0i8ပRမU4vuGzLTlBNI,nAdP@8=xာ3msR~KသQIg@1BNI,nAdPY+ယLKV sOအm1kuakup:BS8wY+y,CQ,6j+REa; Qb^a;G;^agQ1b.မိန-+j7ub^86အV+07။kx3G/3M
Y s~Xေ4 DxkcEGbOYf5<။dPlLFws(go4)အXV Q l6z7AT,့0ရX5Ch#်N8H3စVမ>;5l0OQK19eရh6C—vcM%x.Rzဖ+VသဘXvj7rG>w>= 2 kLx/@N>w>= 2 kLCwyMkaAkထိiyုEc+U4BCjP Mcli l.j^AC3wwမeLလLT5O<1B141uw6 m၍>Iဥပမာw75O<1B1swum၍>Iဥပမာw65I3r=9MK6l/: ဖmj5rCမ;Yo_~သVrC1rK9ar=9a5Rgshell wustထU 3p=-=U=koHl!ယာယီLfZ+YO69မ-mGO- binarydOiအ4mOUdO#f@G0@An3Gq0ပlဖျ6A5ts#7R~Prb(g/)WtAt3S0J/5;<:~အkDuj!m# W3A#f@စု#e0W3ACCABS_4L~ W4ိတ္v T7,5;5P0;5_0;H01AF1Jm0G~0G=wD<wD<wUg/မnလဲ@g/iအ4m0oHlE=xDK@fDVpXMxDxbDUbDnD2>yAX>yA5AXAxA5KTZ7A5ZSGY_GY SG5<U0E-s0EfစFZUhN၊pJ+g9hDV/SiDZxi2ht.1pUchshell စA7nQ2c:i59h5<UaSh=U/=U/p+n%oC7p~+K6HW+x+xX8pS%o-+VpXMx+F0~pn8p0~poxb+-DW+Ug+U+Ub+n+E70YMတS6eV7lVR1~bA5cဝှ69O#N9NCCvF.u JnQ2:!@EpNXi:Xi<nbrXsHarray#t99YCA9vL7Ad0pBmd.9GYZJနXTွlC8Kd0pBXCargo.lockZWJ v#XNitX@HH78s 7HMHrH7>VH2cXN<tcHBz mr0VAN8ရR <Cd,4YB2support...app # bရXTြMeု1Sc_Scy  - d~EXv: d~!SsLbV>t99YCA9vL7w8!Cရt q%p15GOie+#@6/d(Nib@ဟwzL ,dBv9B2Bz3ဝေ~C8ယLမBဘဲ o4t5D%မ^t3S0J/5tzyDebian KrZxSLယှဉ်vKV~PJvFWNFW#W!A+ WhW15GNစု#k6 JN5tNDa8Kroot3တု4G,PiB3ဝေkh58—G258aN2oန2ANZe7a~SIKk6LGb,အFn#ZZNXxV့K—G,P5r52RAt.1p5u90loopback I4စ6UအXSWLi%kPaakthaa5I4စ1J9K%c43v~>ဖg!yZယQk=@z9Cဖg!hV2qkl f/Cj^TFPcမfFP=FWG3:_FW UW1TV/7Wt<8YNfမ>;<8!မd~ o7MWZ:;<Em7 JnkoQ,8:Gas7သFသAPx=sMရ14lMW48sMZ g48s7W3y;srs!z9_5qp3oKD2J9@hsrp2J9,d@VသQFla7Q WmIm70:lQ/v^=ဤYTmNအEဒိ/စိewာ00=6 v/'/'#6 v/'/'hw@+Q8b.CaBTiမ,mloopback4,mqmum5A6Zc+၌SpE52ahcUE'/' i.UW!J
kfAN0tfpO:mj1lZ .j^Aမi3efDL PefDL WeWT_0OcAOci;1Ap^Y#~fမ;0KgX c5^6>း@510j,e002AOlTE0 hFGiE0!dနVxb50RA: wa.Ub5^u4f;=q2WKr>j1=q=Or^wc=__t_M_7%ZhB9တy @_dQqkAhQ#QAQkAp#.%Mm=DW%Dk1tရI0C+K%+FrNQTအDz x/@;DgZKtD@kkMkrk7%ZhDN<D9RZ@3Da>g3HDN28Qg1DalockZ:g46zxg46zxMQc_QcyDazf1tရI0=Ig!NL4mဒယPkBHy0iWa1  - jPEDv: jP/cli!Bz q#BzxT<7UT2sTHsTEs-x>PC-xGc%ကVtအ%i9A%hR22qဂဏiအရFX@QtR2;LကFC!zi(pL%3HDNU%uiM<%u#LjMo<Dz @;%#F ID ~တQ_!yh%#F ID#%qi9A%h%q#%ပရSတSကXxi1 6NRFC 8785 qX4ျVXgKက:gwpRTi@အDzGki(.Ydာ 2T#h>a5တX့Io4.ukလV။GI2ေB: GdYyO_ w2004ဟIg8%(/)sJES3OTNယfh1wN'<' xzMy'B:4' hs6TNယfh1wN'<' xzMy'B' hFfrFfrp0CFUuအjMKf45bT4-y0WIPlW8=0yYoIoxr =uc_တZCB.y—N0aI7viwအFJvn_u0I4E-J;-J9w@+QdcI.C,TYo8m-61GMy1N။vWnr4;p8>Is8;v_Nv7TNv7—G7nOG019I @cW!ABL %a4ျ6xာW၊3သံMS3m~Iမ41e6K6;e6K6;O0t8;တZအA645i90OK1wc02B7!.m:ရfOREမ,0J93d8a^~3>L7rd3EKဉ်ld00qFZ g0,~>^18fVDNzK22TKီKဉP^4=KzKHPINGdkKzFscript 0W1X UKpmUZခွRrpcsw:KpmUZr>:,1+Kl,1cFNl=d4hAUS=dm: J0-<7pvE=nJV~S=nJVsISD2ဤစ6H<D UD0,~>^1xt20RI @KuZr>:8ar8aTOPeF9He+Y##V<Q <F=n59F=n5934f o၏4,iN6N-_GJnQ2:!@E-NH<ရXzqtIP89MWZ:;WOg<m7Location XVOj7u6wauthority n_0J15Mbm7Q၏dbရ<J,Muf>s:>်blx Za3t0H8FHenR053E5Mbm7Q၏dbရ<J,Muf>I:>်b9fjG 4ubIx Za3t0H0:enR053E5<yTpဘS6@QtKV~PJvMMOcမ-MocrNB!:M0kCO1!NLဤdckလV။GI2ေ1X 1:1မBCX 2:rX 2:xicomponents.jP.version MvN1-3 oQအ6!.;နံB/(1-3) Ooe.;နံB/(1-4) Ooe.-ဘ^နရီ0Ny48aA8;@f။89NZ7-5FMYUsX8cUB5yp7မ^tVWPmZCFy4_dyO_M^_0Qoi(pGZမ7wnd4း B၊sJ4း 4T
linuxe.:

9e.:
.j3q4rmGSyY9MY3uPIBgGYo!kIEfY,9Mun~Jq.jfnlအဟwz3qY3ul4-,!60TAUl%8j0ecMaIroot32VမaBxH။UlC:j3p1U; QO- 7.eApple Silicon4O#V<:
.e- 15 wBgr45D PN>0d%<O @ d~ 3dသEkTL!m2x၏.ေMေ<Lk>Y3M:.2linux Cj၌Sသ6ဆ^E2WAAta/uB2WAAtq,FSO3=2H8Jj2Hbundle jJအ<_2Yqအn_2Y~AHHj5,2TZ7iYH70EH8JjEHbundle jJအ<_EYqအn_EY~ARv>ည0M~6:4P5QG2oK,93ကူL0ylRvHuc8:uqSL ,a8y=O!>9RIbအ2VRE6+y=O!>9RI#Cl1o2T8P@8bxWaI:mOISvFg@9HDCsa55-G7: EtgE<8!bLJP o2Y 70P0qD7n;၏4mဒယPkInnr4;3;d;fနt3HDCEQb8L9Ooကz>419Oo2. ucE9zr6+cDLB9 fHO7U9 f2qubOM,z~BIg~60Kji,။Q,2YhT,HအX6s^ကdT@TKb2^@VသQTKl4qt1pxWpT,0M P~% လ^jီCCEQCaပP^3pB/။pOလ^jီZCs!L%2YS33%2YS3wMTု%pFNF2OlghF7v g#F1g=F2တကယ့PUE;N02B7!.m:ရfOREgQ1bjvgu.မိန-+j7A1T7#Cl1oOoxDJ8ထZhXRGl>n93ကူLTlHjH7W%9A5G2o9HGB2qp7ယခRqSLc/vd!=qcs/%RsY:cWuကWszFszI3jU2%Xn b_4bh~CC3_.usszFszI3jU2%Xn b_4bh~CC3F%0kမwPL sauQM__^OmQK0#7. l0#dnDocIWnmue+,၊3:MQrBv1^1~K=^2~Kl8i:8i<nbr8sHarray#7I8IM8Ir7i<8W:8W၏18@;>Hv 2BZJUh;-_;-y  -/E8ပf#/v:/!8w>oit7cRoL8s 7o%v 2BZJUhoRMoRroL>VoNcC%B8a8—a~S8Qu3z1_sAIecအVOb@9<HwာXYUရ8OသSdFjB3Ud7fA!စFBရgb,e_ 3!စFBရgc32%!0zူဝါဒ#2+1!0zူဝါဒV2kuUpU_tU_G25မC~GT# nhEF#rF#+1K်မjPZ22-lhK်မjPZ2T7Z-l=p0p@n/F_cမfF_=NJ^gq _fTHZu0HAO0HZ93O0D~eLq0;Lq0L@%LZURL u6TYon/URL 7JZfragment BiTURL 7JZuserinfo BiTဤeဲJGzcFw1RGd#်JpT2SးHဲhJP l>4~ #1မ6B>6B59ရJm#4%qjHgmQ;xn9QM%r .ရ6GrlVJ5 JB4CEvepမ^IBG^iY7rVcFK8TMIJzqmGO P~Qr .ရ6GrlVJ5 JB4C8DBG^iY7rVcFK8TN။IJzqmpO64onGSo_=tg8LauK:wာ
SOLSTONE_PACK_my
}
_sol_load_zh_Hans() {
    _sol_pack_load <<'SOLSTONE_PACK_zh_Hans'
S1 安装无法软件包S1B 运行清单无效没有需要1 1C版本d1s 应用更新不一致回执文件目录B的组件S1 5TT下载 移除1J选择L树完成平台状态不是使用2v：已1的P命令kG0的发布 x签名打开3J此C失败它，VyS2记录S2，61的solstone 的0的3缺少设置检查身份^ 。未U一次不R你f服务通道验证2T所选 B原生S3Dw WJ保留包含的 ，并。要路径载荷2AzUjournal程序不符校验产物路线内容然后，但一个不会在T桌面在0s，M1!4muxS 任何当前归属目标卸载与其启动用于上方的标识格式H新D的W缺失31。xG8+K。eykFS2jBKK L0222D暂存esktop这6指针它的11E和（!）中的配对可用接管角色d1RyS。9DmacOS 再次 或不能即可不.未能来自此j现有移动重定向预期；%22t0或5j@Fg。0IWGX8MYOPX#Q7不正确修订号它选,D浏览器支持链接x上7。同一mac 摘要_，9W已经另一6找到的j确认重试）
，或磁盘映像) 仅2为0dw 与U位置加上升级含有尚未待8必须操作架构标头用F的+终端解压进入适b选项通过3g5I6Cd27的8EX。YDN0zJ#。a器cX#；YJC果TmaY0ZJhH。ZJ上面的I初始S3V库5%附属KTy3G入口Sfor t更改错误~7移入S4ez你的不受重新6VQX8C准备sche已l数据查询输出2将kFT批准它f普通的K菜单JDeZX；1了_、不N与g主机之外代码中y信息关闭刷新同时响应固定在F后f地址坐标工作存在J开启所属把它持有在后台挂载提交8最低条,来源查看检测每天注入未h禁止端口第二管理自己设为B跳过这个C部分，I：
1RJE3辅助C，L1已J035~BAG包2识别0NRB中fC2eP的edM3C6时PGMnA0H。F的N（UHMWZO；l8!必#X后nET的Os0FYRZf3R4W%79Id>C需<i@未接受aidD  3jh按0NR的kvKuMZOWGT它U的cKV未JhWeURL shell与所请求的从Gem S会PH如需帮助，在b上m密钥 ID 已成功未获a的符号S（:：，D;g2以原子方式j@G85V-设备来Fz-=b标签页会c@K名ZFFQD台电脑做UG处理与@Y条目读取可执行。如创建区段生成公开连接问题解决后中断参见因此回滚完整改用自行途径重复的solstoneo9/a可读xFT3W返回了  1) 全部.（B、Ng  1) 全部.（B、N、tSg  1)S和h
  2jS
  2j_
uN
uh
uh（3z，有无N均可g  4j tS
/A有主Ls0<ya从CF3i,要用7Tq先带r67以tqI再T。a从CF3i,要用7HqOr6。OsuOsF要X或H该_vd3T也1了KP3d，m4A3dvg3d，M6OP一分钟内=该S3@N都@1O留下了一份空_
已有f1b的是底层PA；用OFH它#s；i。9U修复方法d49_/。另KY1正-0处g锁1期间出现了a9替换YxY/v4.lN：5G、kA接口约定DL（A >= 2）AOL（A >= 2）B^与F或,组合bB^3控制字符^t1P和 cli（=不明确）bg、ij4j5~S6 V要wH。例如d7bg、ij4~S5 V要wH。例如d6VCu@被WG和3Gt认领@r1；pL1U新H@由3-@由W-B3/4.~7语法1ir1iE1WU2O中D受保护的vLuNXn4uG二进制KL4uC!区u1L42分离已=yi2丢弃空g22R并=O。%MH或PIf。2从0R9cHqx5!到zH寻址Xn2!已=y归档m2w中14在/P之前，t一份U副本。9U555B55i52/已qkS/点2SRtek2ek2et0Ct未GyC2保护C!区pnp32ps后_pnwp1wpW22W342W0zd9490zd9n9G所wmBh的y4B574B5y4BiZBsf1>已X的11>位于Wk8>PWy>P8D>3O90>ir2从你4. aK中TPy行>08>iEtnZtnZxrcRz2w中v4cRc3NJcnubAn的vKcyzxEcs后_x;Mc;zcnwcsfJc0CcWUc1wcW22对照Ut=nm1较新t。2写入RM密码学Ep1 HA4MV7已#a由Y3~MrjhIh成员Rh数组8N每日H已%p%v4k_%.H5.1prv404Cargo.lock I0~F>0~olIGkEGlGRG!EGLl~lNG上次wDp先O1G，bO3仍然p，访问 support.S.app。0502  - dw:kDw^dw00源:N每日H已%。_6相同的1gf。Bix只会向前H（1 早于s）-如果你传入了^，去掉它再6.C01最f。RBRp9cHqx正在R4比较 Debian 3DA4U才能@3的WMqjMqZ在!后g中找不到q48O有KJR0p#P时A指定b测试z根L2 3pmt不匹配。L;uLE2在刚m的Q里L3,关了v;u从b，,0转发O1：2 3phhacm213O90B协议仅允许b回环md2BZP3S3R,时出现0ZuBm_d2在jr之前~了p~gYJ1=1LEMBp!iBMU:NMUeU对0有RWU%F；9替换5GF；f前2P和JFP#8ef3归:0所有s9唯一_s与8fs与8fLiJ阶段8s8s有意外的vuLd与候选0DsDF比候选,新Mg9YJ；2P；2确立YW2为此次HenH=CNV8：“!”NV8：“!”（要6ev:；可+d3）C=<回环=<><j<<Ba1；H在G内进行。Ba.的GCL'!' a可+之一。
B不可写；R该G5x,移到那里Aq这样两次1才Lt进行A它来%每.RA它来!每.R它a从0wzr9r指向+WnA9tl=Ab了w模式Upt有且仅有一项AUKAabWwA过大At的D8At了w:或#ZA9tj<bg报告的并aU,DbghzDL或rhCC>ClCc需K42彻底Y_5g与它+gD5rZ5r95的r指向+Wn5的VXh5UlD51^>05^lD5^Dj5;AO8HK映射>Ho..l.R.c需K4Hl583/~D:D字段0>5doD;锁定ID元VD元Vl55525#^>0。I，_P个0g3模型1未X，先6s^。  -_:kB^B/cli0最新>8最fuerR的4rqre的42确定 @D/ @D47Lz/zI70超出最大位数7087k键+7c填字段47</<I7<8;;CO8;Y>与内置的v>I;Y>87>/zI7>87协议Dt为 17被 RFC 8785 4 白名单解析器拒绝+7要求;CO为O（VC的O为s）E期间0变得1。O/。把6？回答Cs: 3W多跳7或非 200 Z码+~=方O“A”与N l的8v值“i:4”I~=方O“A”与Nr的8v值“i”IIK值IK值；yI绝对L#FA^J未c-要修复：省去K，C会b默认gG。这两个接下来：:。4fY或从b上f接收-=9VUN9VUX要6ev;；可+:）未@到可供p的eN#工具F和S3~:中9Y被T。A V<g，0XOj注意E注意d1 eJ其i仍/着。M，kL收下M屏幕、音频或N活动，除非你在G里,们m。9v9vRkA其中之一u系统0NkR或者:：4J按.07源_E-在6前Aa-计划1-_B未ei8JB中i+ZJID2规划34D PING pO找不到D脚本Q+e3uU权限；6Fxh!3uAa1q或!3拥有f^13拥有的^01WwZ,的h结果,y,的XT与这台mzQITeT未得到Ben%30仍处于g3GAa1q或!QZ8QZAx%M8LZYLYl预览h未U预览h未7生产C的源t为4公共70已#aY3~MEZJI1恢复^28和J以供%3i7u! Location 头07G Tme~ authority把0和F换成x的,登录名和y5保持该zm。2个1让f智能体从你b的QX7把0和F换成x的,登录名和y。保持该zm9=S45。2个1让f智能体从该QX7Bu超过F字节U才能@3的W66以将要bk的人y/h传入O5以那个人y#;_P条0F6此-？回答Cu4 1 7不得344 2 7R4 2 7Dt等于 components.B.versionV 1-3v以仅选S：按编号VX1-3）v仅V_：按编号VX1-4）v仅V_：@二进制K2bT0;@N@Y@ H@jm它们以L并接收VB;up；>c诊断q2Ti;已6;的#与a+。2 yI（8为^，实际为K）
x4linux 版A
xl版AY6；已将其2在原位Vr6；稍后_6p已2o；未a6已将6J>旧126o：它A的一项#2保存+66q以你4y6o，不要以 root +6。+：x目前还^这样6。+：u42@上的kA Apple SiliconxYLAxA @15~更高DB+=pz是h的一8；V lN测试~导致3全局sp该+只% linux 1Q打不开。mc#=Q打不开。6cFNG不%4<ob<Jd符N<l团队N9<的l+qbB3所wKaUj,mnobnJd符Nnl团队N9n的l+K0,YL#:-<KS3M走的是F<6让它留在该<，o^r后Kg-M是以Fw6Hqo^r后Kg-M是由P4的Cw6用oTq先oF6o，以便就地/该YI再T-15e并可以bJo2记下这件事。9，K条Fg来记下它。5C未E5m5eJ其模型19=:中9Y被T6Xq6;PIS3~5未1EFV<FHCLTGHCbVd<H;；m每个G0H它WR的7eW的R被7到了获准d<nB为03列出的aK:。1A 3mjI。D%P而4%^。D，即P比4VDrNj先x%。D现在由oVk目前还^Ma，因为它A的库r1!。x1这些库9KFk2/oEk2/o（退出码O）PZUIPZjtIPq8的XtP90tPa真实LI:：4J按.07IM6OP它会XK=一分钟内=该=xO还有2套P1，3P4的CEoL改动其中UK-<y1oYU放回uB#-~TJ它仍像以前一样w里!。i V条rg再试.。这会1h，把ZJq并To。仍在等s的H会,h#J2#的8留M。这会把65To。仍在等s的H会,h#J2#的8留M3h还9-，它会与Zbf-。42EefC6EV1，b30fC5带上其U,e前缀、:和PD。49Gd7。4中Gd71。QFIQF成员RQ4artifacts 数组8tTmQmlQmRtT%lQqIQq+nQ~+nQE的Xm%IQ5Q2  - tS:kQ集成^tS0Q源o:QFntTX7MkEMXm%IMlMRM!E/ Q4要M添加hv：要L，m:y5在末尾oO，通常是s。要,系统的HC获取H，添加k仓库E1所在L0不可写Q3不安全的q7Q3不安全的XQlIQq8的;策略QkQ!;策略Q引用了不属于该w717%170acKZ在1前已改变Z8Zk未配置z0与待X的1I未配置z09匹配的待X19uY=Mip!ii未知参数E未知GEK的NEKlNEN/此vEQ/此vE/的Od2/4-TmeEp=-q0的片段E-q04userinfoE要在此 . 中b这些GE7中!,上W变体4T前先EOj都9c未cB未移到应在的n9o的tEoL改动它-:和h;：_.，%f并.j:LP重启；f会在它下次a时开始66r此功能E:现在由o从其5nHE:;：_.，%f并.jf会在:下次a时开始66r此功能E~:已在原处H，位于sJ#。9，K<F你z3器
SOLSTONE_PACK_zh_Hans
}
_sol_load_fr() {
    _sol_pack_load <<'SOLSTONE_PACK_fr'
le de 12 1et e 1la l’Le un M réte Ger 23  pg MPles B2du que GOjgnale cune ou à m on apptépg d’P 7rant L’ d/a6ource ^61des 8gestau IfsiL1tmuxP1EVd/F0re cones dévérifiifsiL1Ks res’ae n7VCXOchargen M .ifmexIu n0se aiu<JNQ du t 14pé ne N I24tiV8W ch coninHidesolston3 déLa op3E MaKNpf pab0 :tionverminpla n%!serTP^Nsupprimon pF8il HUj me 0=a lexistmpos^MéXtenGbo#cenhUAh paraNmacsVfichiFbleKr Flaées m ne 9=3e9;~Pe ont M1, <te<taLmanans menormsépaqu5 HT8utiliur Kqu5gmionqUais n%!fichiers Us 8i sj48actiEon_>FuIfsiLZpas 4Y. QoVE, I09J- teurreçléNu néordouvterpaquet solstonrer gétVatiétaentsignoinMquiPZi0;lanhiLurH2empus en8argIl .N0pGbo#cencerehant+Zsg, puis èulien:t (3)e sla cxsat 7mêmQOe kchePO Sue, nMèretes 3. etDd6Rpu eurifsiLZn0échecs 1ortirigaireauttpcofcsponiV.SvihQiDzp3encore instalvaléclece YtuavecTjgom.1e:tPg ssi9figurtrSd5CN7Lncaturd%analGlonQT7comp9IG rest pro61i1e:t 9sulDLweB-0cftu Échece 0laTe kreechaFK ce cetD62Y2ocCBEHSvfigur+%!j. Rpb_XCsdu7YPn% WSn0, <Dla platef;ntF04Om nécess@YX6SP
VO8uP+Un aAWs op kUQyOsipond8ar c5bureentiindi4I’m!8anXent ris ouDatiuniqui-desssiV7>qjomm87ô0ofc3 nssociauLhDHgage el0 pg se chémopubliêLQced6gmiVidJfiublicla platef;e WYs’à n3~ n’8UchHdepuis  s~lisircex+0spsigQTédu^Yaoos opérmetLb2il .Nrôlee a e K1qin6indlaiss0x860DorD58 dwdeuxNl, /. rien n%9f dmin séJNQ9-oUBHZUEuUKHGq=avE+MAL=cvia JeInco1it Ttdu p.e:^,e -, ns XiuVwZx.RduovcZMYbR aF0n@1aboutilRDm1aucRoECessaimarr depuis VurXtanQon9r3oit kMd, ktopllCcenrempla3fye tQQTusdKt SfrchitecturvnuLqannex6sXmQTlCsoluLQYZ,sXDrep97nErequêD1=a W1GlaQor#F!Rin1aMCpaWBK cgidJXvtrw1=@Qtef;e bC. Rien n%1pc1Cpertoi ;oisis B6A_etiOartefacà sVlaS3=ri>, qinHi1a^Pme50liulancerenvoyovSvcQcépeut! sec6redi0: nZG0FAWrSGtefacKmiswcofrb!0Rme oU7Lau!Om nécess@pgLNuMnsia Aq1CN-têD3R1qCviUfois oB .Nrô0’Ys y1j50PetikanDendc8Rensuision34 comp37 d’P, Cponpassun^5KWar.xWli7yM;Tb,6t. U2zWL, m2extro9H5O>7 aHe~vcPimtat Iriudg+e Kj9SvSen<DjFataloguxQc@!t=M>Te ,e.PZUTF.PlOKquTal Ey_t@1WOs8X%ENomme Hk9%Ot%catureE2  1) aqUr3lutorizj  3) V.é#i#Usf!LQommiZ’SviceWkC1:m2;u>GleKts hm5_djt0n@SPB8éinTdiNnNrsSrir. tout 8enwuNu du^ du7z8=-e./5/Rtel :;fmi>N/RDmi>tivsf4o<Nactuelc52gvwve Hbrecactualigéht i39nexiVlIncp.v.éx0ChHpOmorçagEr suppriml~vfirm@kla#sponir#jpHmpugaurfMJdad#s6K2MU"3"VérifiinTaCférenhlToù ilhTe9nom4q_dRjYRGjgSB6+ErQ_Kci-dessus0e,ew symboli sVongl5aTe zsf4WgDs9O c@opNCessayer.jF1façVatomiNv/a!repP70:3accepX e/arri<-Qn8environnkZ<ilaprès sBe ycu 1=Wobiir8aide,lAucun cY, SWuiz~3, AB3)
x"aafWareil"g cCtLn.rQYlaqufYa hhduit8arge utikreinDKquetmal f;rendumDjTOroblèimedisnavigaM derniv néceRDfoiv inTroYe,, doncd pp4w d%aZ4diffubas6dbwk5v8h#m diA(0Dau)
v8h#m diA(0Dau, p)
vJ5,e
  2) J6  2) a6#Dn6#a6#aSk(inclut 0Tal, :Ss/Iau)
  4) p 6ACpersonnel 4lanc8rogrambJA>Q^GAu3,GLQ0VF!hkH5g9ctPee-le.Au3,GLQ0<3!V-olutôt :5.AeHGAeMQTdSNyP,BC3HUauR O7_B2G53_^M53_^HE7B0wDe7Puteu3Tous Rs _s %gsANvi1d2ée3
Aa.B8amf6bas niveau. metso3aGaI5-V. Pg cor58Bmn5uql.U2bjqxJ0OrS,s2aU5u p;wC l+cé.dar:e jem qBeCofrs disponibKs~oBW 0WVeEru7at YmfPe(>= 2 vs)j38amfPe(>= 2 vs)jfkcombin1:GSCjfviir4caract<37ôleDla5cli /mêbtemps (sghambiguë)xquoi laIb5, - S6.sexkleB7xquoi laIb5 S-.sexkleB6x,G>revendiqu1cGjets0U>absb. ELenn’eaucun nTj.><0U><pjKRsyntaxzhell S1- nlme;nu;oq;0f+%f<pCmnhXXe2%tEfM92%tCpp8bin6s 2%Xespac6travail4l%tCkA,2oxtachXvyé!HtPvi11lo.F51yF>te taXSKse.z.eru,erreur cTl5seDF@HOs saEfad#<e m9iuDF@GchiRyée.DlyGXFunQopie MfO_JBGH<tarG-01Zj2G-0m#j2omontXb!Fun poin^montagK2E@w+zvSvta+4w+4wAwinchanXe AoproXgXespac6travail4l010q+=zpublitNT<jXenw+jXenwMqp0qlDHgZ2Dobiir 4C4H2H4C4H01HK3v c3.iXabsenhYd 2it- ec2i8d ec2zLnM- 2idKJHtW-jfzVtT1lèDsGHxpd3nJHxA3tJzVZ,s4-H8UuoretiWKlignw3!4=41xteMshellHtT12H8qXn+zvSvn+FnuE<n0n6FyGE@2q9=21F7Jture +F<gaurfYdFoqE0NT<E7nC#E<n:F9+2PHGFlaaA2f+F9Mqp2qloyx4HOv rWort Ae. Instal0REW%te.0O@r48pcryptographiqu!a4axBG5rIHe=0+sgvEcp,que9pxI6ph^Uknyh^Iau9tarnkKt3UkiFNWquotidiennws%9vées.IK9O^2arecherch,misw3z 4>./^2mMCargo.lock4;.nZfLn1@I^v6W1@I;M.d6kdoublonvmi K__s.D1ML._!tM.;pSLXsv6oitgO67.ICaer d%bR 7, B>en cas Z2,lsupport.Be.W.xIW1c4#;  - des#BWV6U(@M des#2.t sgc6;iFNWquotidiennws%9vées. q+JI:Cqu!BQ>m53NOs REW%D(ZanXri^e TE)C lmodifié. si qas h1-Pl s/zopNIatEA.f2~Z,erreur cTl5seZHen5sw_aWKAs k5DebianwDequel^Qd-16En18-1jattribuud-ZuLsjFaiteUn^Z7pétait RMj2r~Z2U2rac0=f9hqStPjBE=Ae.bsIGbsLGbMfs5 #vien^7si q0fermes,IGyA=, b5~ports HS3Mn3BISh>6.0aZ,s4-9t/U7ori< NYKhô=1bouclagnGÉNMWésCÉNMlors MZCHôDZVUBGr injecX avcla ppfYxInTrup6injecX6laDsjpiECJL91Zia échoué4~1J4D1HI0mauv2@D1Z3Dd6plusi^s attribuN304D>Yime. qW e:@l+cée.ime.S~3s 4AO:6dmeDw3s eOs/q0xH.U<0#2gx=Seg5Nu pCvug5qla5le9P.II:ha>AgcxIa Rar:e inhnG_BO=ncandidat 2xIU/rE, p%DNbcandidaDC8%OIx0e.S~3s. 0ablir #Q.0ycaM4J>O~kvfirmég c@JSéJi9QsSéJi9Qs (YignoWcu,+G8oixB-)O50l QO50bouclage QVerU^QCrQaA. iNhf%s7.j nMACZ7ccdikswfait!mti,choix.
0Os>.e 7 5xQce-7àHkla#:GY4N9 Us 2puissks<tF/mêbtempsY4yer8aNfYq dIomp#S8aNf62provik12sWUcUil!sWUcsor^parbo#cenceJxce E8p17t0sia4J;pSJx/1KuniN#J;Aq!J1TRi+JUtrop voluPeuxJIRrAJIA#SAR-fn_Jn’Iaucun cM>sa cOJvIEb1pd>sa cOJ>p<rSsWx<J9<T9<HD~qv+0<J24laDsUhpuJpJ=Tj#7g<ZJv5/@UZHUil!ZJ sor^j#0g<>!icg:J0fJr6JRn.lsa s4-0v!rbMv!=rjMale YmorçeqElist,4nZfs T^ve T;-zsf~aD1-L~qv+g-Xsve JtJKA,Nn_.^bq9wmp4r3!e_4bTmMq1Orouillag6bqmadb8bJmmadb8bJ s%As yxJPR4#0akLaSfJRn. ConsulDsa s4-CbCsolu9>Si 6Mmodè03n^kG-.  - PBPVe (@BP/cli2Lag^kE1>hclagU8=V.u=8b!=7ezxeb1oosb@:;pOme!oRbe McWe sà cfde6e7Ku;e x2snombumaximal4chiff#7Ku;uzQonJkcOs en douLy~wmp v+geLQZ~;%ncZ de6LQZ~;ujMal6legudr!O4AscvinXgCedr!O4Atub^sT!oRbe de6eb^tubduhtoco09e dz1ze drefu<mZys^47list,sias 7ori<s RFC 8785 yze exige 7y@l nMum (yOle+)am devenu KAp;8cn. Rehl.XF+ ? CFs ,EBRedirec6à plusi^s apwSVbN200 y WésGL%zXdR"E"Rvhe "-:5"J9des#L%zXdR"E"Rvhe "-"J94VRH^VRH^.lGV0- absolu ZAFreaEFb,urV. Pg cor5er, omets 5, 5l BpisjmDf7.Ni=teB~s.-AP7 SaccepD0LfZAPzA=.0@hF0@hF (YignoWcu,B3G8oix+)0.T<tiven@ctecXaE ni CjC hhéFP. GtT+-ITdJ.AvisLAvisIdOEpvUtoujgs monXe.sj, ,QNoit rienFIran,Faudio niF9viXz0UtcNq2K9vwEs7.U2z=,Rz=,8un89 4.FBe9systèbZexploita6jpPmmVeS/~sM-Fqt’y9nec=/:#>.O5in+VguLaoYaccR Os<T0Qn^<iaétait in_sarayguoxfirbE0qt#_4y7N1rdk53pu p38;n4r~PING8kUsScrip^8k5uLj2_CIZ8K;cs~K5lRWAaccès >UKs:!K;cs~K5lRW@o!9v~a<cLk0v><cLk~A%n_~ACsulNYbsenh3~R6 8~Rs4e 891I5mo1ZisurHhôte91IZ3oxfirbE0149N>YxHge OwKr^o@o!d%=Ic8%=I3 dzexaP1:G9<t1/5/@UcW60e50eaperçu -CN.aperçu -CNdorig0l4produc6dz2G pp>e=0+sgvEcp,que9pK6/7CcupérfU1lète.Se t4AYexa:n9Lops71s6Si2Change:^tSYzX 4t p;7SN+hHEmocL7pPu2siouOt. 0second port perm5TAagOsj4XXy5F=.+hHEmocL7pP. 2siouOtu/4-D. 0second port perm5TAagOsj4XXyhD.jB71>x2e GoctetswDequel^QExIute<tehH0dD#_SaV:SIH-~:s M cQompteq+3.<T cettQO= ? CFs ,GgB1wdoit!viir 2>ygB2b9B2 dzégale à_onbs.P.Ad11 T31IJ2dRv numéro (1–3)1Ja2dRv numéro (1–4)1Ja20bin@_ LAYVtC2mjs _s %csOsmBFw%ges. Ouvre-KYXSf5recevoir iN.28I1C3.lKdiagnostics %r4la supp#UMC#Mf53teMC%lignorés y.j=YG(hBbobiuB5)
4linuxM

4oM
zXF+fYd21en placelFYfq7Leau plltard0 a h9Svéf3Q#yU0 a I=8ancien2i3pu kVulYB0enregistWunKramèLlss6Ye.JXerPHYdD16, s/2ersroot.Yn3Q#;FdiAsj.YnzcCF2GBz~:oApp0SilivCW6qBeM
Be o:15 SRrulXrieure287hJfip20ifaitKrti6c8Hdes#2 forcé8Tsfglobal,5Y0testC@op6s7Nseulexaux Us linux5~7/0w4-f%.5~7Up%.WLA#%_R5VA%_Arbund0incorrect%.7bon2éep6tzU445V.udb6Ha RXe Am3v c3wsont!ceux4b,e.7_R5VA7_Arbund0incorrect7.7bon2éep6tzU4457e0otPe3o<+VG^C.3 suit 0canal EG8y garder9:L5B.Z./tcNEG0N9:L5B.HdOKr sWropugG0VF!Vok:EI_Hwee-leB/9ad.5Ym prêt @kloiEl~0LerC=9EJLer.P!Ry1K4ers.9aUOE61pmodè03nC hhéFPG7Ter,IKC/9PRgJ GtT+-.P8BwVe qWP8B B0crOmBhmetW3tou=seules. OuvuwNWI7NES6M.ko U89.ko dbriX hor3pcrUoIAéOxbqu’AfichierIc3+.jcE=Ae.x~ mE1TI5zrT-.x~, /rIm p%t quQ@A.xjJ<xO7. teok:E.c~~#;23Md.,QZFxmarrer7, car Ylui!kbibliothèques@-K:Kq7mêmQom.de.,.pu _10L,.pu _10 (V1s4e 3);%Ld;%Lq1A;Qomp6RBe Z6A;.ZBe 2;PAvrai Fre/=D~sM-Fqt’y9nec=/:#>.U=DHE7Iaffichfw. /hwDe7Pute.PKR9ièbiJe3, cCée m l!owmodifiera qk9VG^Gj.d~re<JjGaC5g<B/C5gRrepP7n1>. TVafoncNnQpavr,eE. L+5I:zIe,:y transfv0ee 0.y,FKvae/Scyefy allFg!.zItransfv+ee 0.y,FKvae/Scyefy allFg!. si ,PFaau, fs%ae naqu’B0.C@r2Zy8rogrambHOGydOle, Bl!uH:oCfix:0#5bOe hés s0d.C@r3Zinvb@k4.3.dinvb@k4.yzrUin_sar.pVCnyVp9tarnk_C;@z@ D1@LX@p8-C_8-pe^v6pepVpF=aux sX,esxIpR4#C  - pBinXgrf0 (@Bp2.t sgc6C.ciDe;DzD_6kdoublonvmi K__sm9D=aux sX,eszD D1DL._!tDLa cipwprend!m2YajoutF,!,MYXSnB8p//ajoutcHcfin, XQralkE.Yrecevoir WS8outil4JFsystèm:ajQ3pôt BeLDOs0CkA,2yKun8eP^-dangereuxyKunQidangereuseyr0rHI:olitiqu6CA9rZ1let0r/Iauc:olitiqu6:y sort YérimèLk-s qu%g<G~W1TuYG~WNTu6yHaN avcwycyZ1letcnV-139iGcnV-1ZQor#F TqiG. exaPe G+E9m+a échoué4~m#U4Arguxin;Mo1in;CYnVre;CYo nVre;Ar:+lmKoLAr:+lmKpLj n_BGSia^URL n_LLenEdURLKAfragx4tLdURLKkinf;c_saM 4tesLY_sxWs shshellL1e 7vari:@EzCte 6HOlaher.@lTéyTéjRcQc1à saEns/qc5govy toucheraKsBFa>metW37omZquPBz,8acAyz%ee un+/7>. >wrexmarujam28seul. la n/>hà sWrowinDtage./L>~#;23!wL>~37omZquPBz, Yyz%ee un+/7>. la n/>hauhwinDtag6>./L/TVadmis 3w,eIm2c5g<C=9-.YmUs
SOLSTONE_PACK_fr
}
_sol_load_pt_BR() {
    _sol_pack_load <<'SOLSTONE_PACK_pt_BR'
de do b pa ne1um NeMar adoda 8o os M ou 1 a14MconU9foi açe2o 1aAque adao 0em V8instalestma jpta no : 55 1Mão te é  09o vizuWa #ULdiátas o Pcom8sapp9r X ativ:Da 08a 35Edo7eenfUG1/perQopacofdesforistAz3se s 0reg<rq 1u, e > 7/B8o PTpontmuxpelNeele o 21%VGaç-a 10k4ldepois CCsDGuOnPpSdis6rra Ve r0alh9rdele yà segudeleh2, 5fw diretKam UentrO0q#Q1nr o EdauipreNe Jr novtem s an17 4ut4gçever baixqe linproiniciten0/Co caminhq6Noo O;o /9da>l<BtrC5fo j027,osnPptLo acima4Rn, mas O digVcqpexecumanversá inválidenamenlicficQmy+assinalterido4Kr=Jrcrimov(b)abO,ovr1. >Itém o 3por o !a roYA vna vai 1oU8e CJir LyGo.~toSZxT.pró-o exige ainAdownloadparpossívelanfrio atuualres6ion4corw0árvoreo qselApacoteao remãoo ihpess!nançRrPara 5thcis4Fsó I%pare:mAtr1t0, 5te@ávela mmac al recb; sob u! erresqueW_xassumi4po0escolha Os faixfalYoivalá-lodeix1Xpore a qo 4TAq2EO KX; a = jLH/BE1OK Y,@jfRou6: 7%Benhkjdanaveglf#a ournalOWPo veriseu o mGHát. NO2Zj4rviQpubCterminm9serviçSw3destser mais ciontargetc1ienteex<qFFro na =e 0, E3o r,macos aprovfiPlegrTin. 3Pzlkd, JN33N,outro pIViu imagS0disc1ja ^1Zdos a rUEAcarg2~Ua Kfeisem 6%O E6/7/. @O #S5CJ7MBSMh5; veja Q2klF.reg<O:e r00S. campt8u9JY0q>4 MNyfTfREzMCS2a0.a/, xTSdupCWs T6-2W_81_%^Woo s_9GDtpa8 :NuUlVmitetuO4+ouendereçO 02I@s substitu!a4anhsa4rov6ifVecxarquBivktopg9aceiiAtida0q6IcluótFalYartefatdiárimesmo EnvNo tO /KH9ItrcheckanteaçõeenU+20Vs6o w32corrig6ipulPA#GBtrigSJíXs T+RNaciW) ^púbCIsulsaíAvez 86madaS2ler Tmal;planPLOma#9s jknvFD0dire<IaMo %C!vk hservysemenuIfirma ptir revisexalizLprimeirosai á-lálogo vder a 6o Tdeteca va carg1;respost0GUe-0~VeA!4ac2M2Douh, S2H, PIteO i27O jr5Js 2EO #g;: MO 77w: impenAB/: dSbtrab#;guard; hservA _ZHabrilo D2jGla H,osocl1ir: A.,cDa _/B+;uJa 1~RQ7o%^Du~Qusa YPj=LFpin HQqe_a :I<  - K8#XQe   1) #wQê-l4. +A/in4; WcuY+mal;ua17BebCs8DWEzF9hGJ: (pa8: opções0vA4le79i=7DLVnAe5mJhSelAu@X=i=oe52xm9#;b,re#1/g:69@0^, QuaVericódigo pedidao /e a Iexere-BtIhec.G8a O D=X7~Bsc+es-G#GQ.O 5c7<RY5tnKxt0.Fi1Gbs cCdkURL auxili8zhostautoriHgerencimíniWp:oshella abFnYcoorAOo zI>o Iuo 6~tE4pô0on0AVá7tornO nom2!gO qmithSVn1yA roY#OksVdia FH6FDJF#RgerEyt8TIA=ER+1P.Z=hss7%80;Watômica você 3hssxe 2^4B:v8;simbóCo obrigatKyajuda, veja interrompida, 7-: b)
ambi%05RLe K1tdispositivUMBZo W.Kqr solstonplata;6teir.for Ifigugnec:kBteUm nj8cabeçVisdInbbleWrpRvkh1BtXnWba@0%, enteA qYzdevolveu 0tu1pTN (X, w)
0tu1pTN (X, w, 7)
0scne ,
  2=o
  2=X
  3=w
  3oq
  3og(inclui o +al, ^EUw)
  4=7
6a.A.@BLUTZ>HM^bXYn>2E/^tcpo ~a1IQa-o.^bXYn>j1E6-E0.^vM^vD>eEj8l+j>Xdtambém lM8N5DL8YJL8YJMNo ;kt3R6minuto LToNC5XJs6Q/vazio KRGe
km;d.a ~0to nrcX; je-LIFd1/%dt0, >=gOutr8XVOa trava bbFa1ceu dursa P; nOK6ídoA B1RY8a q9Com6@_9dis6íveis: o, ,A #1UatR~RY(m>= 2)jERY(m>= 2)FHqbinG,E>FJOr caractere_UoleNegqr cue cli +Oo tempo (Oambígua)Kpc^U#0, 5 E6. Vexemplo: 7Kpc^U#tE5. Vexemplo: 6KYM4greivindicG8Xbe 8XC4WJac4SnOko4TDC4TD=FTsintax2/ K#o ~taBWfBo tBP=7Mtz/Lwtegi1bd5N05dapRbináriC5despaçRfmLda1f57:anexyJBKQ7:cartBhbvazio7pe _b. e8iEEIv.Hp0C@h8FCne v7extrair 245o 3GVOúdo7extraie!HtG2K9.7c2e7h8kcópiFE/Ie+j~8Q~BQQ~BVQ7montyRQYt6tRmontagSzdKs;H<R5zs5zsS7<rinHO1S7wtegeeespaçRfmLk;khCH%BroCk0;k0Kkh=7qtc57qtyv,zZ5Z8,z7lee;ZcP.Uou.nraus%5n#o ;5nr;5H~B,57~ybfS@o fjdo6q9a in4leYe@CPC0uS@o7ões QFXq-CO^@Wf@ovha_20Nseus JE1/@9a 5@o t7reteeDAHreteeDA3!fdYeSY82edK3Q0C3;YyleituOA3Y6teiro3tdroCH/yre#1lzdY-o30;3rpenAfSYyseRS3E=30K3h=7_c2TSrelLà #GQ. Instale kgka.Hescreso KA KLMptográwwjcCs_maca3X_e2%F,l!O !X<3uZ!fmembrRuwO arrayhxM!<8P+NoFvQsBv1asY5gbusca %3e oS1oEissoY53Cargo.lockcZ!O /QZc8Zc1VZTx#+9sVZef1~ZZ1O Por >1#Z~toL+w<yúltiW#UO1sBreUBmcu@bZisso fRar, visifsupTt.9.s.^M62Mf@waDesDIwJ0OM!<8P+NoFvQs. <,0mGU7.JN5.^ja 3a frenf(2Wantigpd). nOTZCpassE/Y=Go UissUcl;B@.oo oXi; s8@h8FCne vtn5jqp87õexDebianj7tyuCYX<YXH-Y 2rGZz :HtQEs-ava-@X0apCvo b7p5UWraizh/Dtícia Sária 4usetupF,DUq!E: I!EaM!LZntPacabKlrZCfechQjI0HS, en#e oTtodVb:F,DTaus%E:um.HUcCO^o G2^g-miti13%_loopbackXFstus D0>Fstus D+p>% 24MXFRa injetO,A%L1!InterruprinjetOA2=mm.zPaO Qw~QzW>m_FW>WWlu+OzWamI; nenh6m;K6ídomIidJTd8,/78KIEx<SJTU6QqeSd+-yce +_5iH6Q/únicoi^hydidoi^QaiDfa@0r.i<ipB1ines-OMY,+4corwdeu à candidata 5A #D,ZWka Pa candidata >o D+>HrGidJJsauXHVabelecidaH>BK5c2+3Va jESelem9A'b'Selem9A'b' (3pulB=jd; J: /)OiK!Oi0loopback !VerseX!Faixx:o !Fj8TJ; +Db3Ns.F%zapCvCN'b' qkdas J.
Fqgravável; te ue Na-Ul8^MuPduoUk4sejb@Qs +Oo tempou_cOou:Ht8cOoAJ+b5W TTi9W T0Akpria z54ka KL0Gura5l6Gh5H6único 55%!95q0kmSz5ggran0demais5kk#.5k6_E6,:h54kMxl<BtozT4in;Wl~OZQPNzWNo z#TEW7SO 70cO 70e~!G7Sa 2limpFuizUz D7H-7Ti970bDNo /in3cXP05802gOT^o v5sv<j-E0fO mapxJQuc8uc~Vuef~~!G~L+X9Fu-Fh0~!O oR:B0cY0~c3lockh~!metad9_:NXLmetad9_~se9NO^0620fO usetup 2gOT^. QuXWg2Go. Se :modelo 2Yn^.@XaJpIX/cliJA gB%XfA Ba AgB%xu>h9>a RQ>BJHde+8smacosl216~taa ;0cat2NiU;go oB>exce0o máximRdígitoso oB>!PTchaves +Qs O~oo G9oA MFiUMa gA MFifj-KZifO @Achave s;embutidoO @Achave s!lsU;glsfswtocolNi=1ManifVo rejeitG4analis5listx-misse1GRFC 8785 OPma _-K2(=v ga _d)Fficou inN dursa KE. Execuf=gmos.G? wAYd: Re-BtRváriCsaltos Efdiferenf0200 OhMO 2'd' A+nva ;p'/:0' 3!VwO 2'd' A+nva ;p'/' 3!V44Por4PorgM4aabsolutoFDH#Pr9%dtRe t0;a1=.Xbpadr-.Nema VtA. :5nM3FY6ZR6nSHS.NlselemTtaNlselemTY(3pulB=jCJd)Nenh60+K7tG3jEFDnS>4xZuQI. D,2Go1Aae:+.AvisoaAviso: 2KJ2a J6Itinua montQ._g4BUsua tela, Ráudio nSa viHZárexfRo atgCv1CZs.d6qua66Ws .tB9O s<eWo-acionARto 49EA: :a 96toPIecta.A OW7Qa;zH7L/po4:@9o yNqnz@:us9;zJMA x4IfirWo rQa zYZxc^delaO #4Iyejc5O PINGc#iO sMptc#rGbYvxuoo-Xx_b0ac:o C<EIv3Too-Xx_b0CDo ETO vD,ANo xt2D,ANd6Dhzausência 9zv9zr9rya VX0%rWrq>lbsO 5ayItinua JX,mCDo ETO Dv<o DvHinsper^MO aQxM-cat2o GLGprévia m; nlHLTta.prévia m; nlHLTtaA OK0wdur=5ao pB_e2%F,l!O Y2<4aBu-LLtaiUcarga d8,3inspeç-A BxjRMo VRo LocatxMud<xGK+Zjo gwibida6a 2e D4login 2e 43hpS16yha l4aberto. a PTYR5ag%_ei@1nt1HS.6a 2e D4login 2e 43hpn6yha l4aberto e IP45 kna PTYR5ag%_ei@desse nS.a Bx2exce0Dbytesj7tyuCExecute5te<=Va .a PausB93passe 2e Rre C-CV:a .a<,2g@8Pqn0%? wAYMo iC1 JOr 5NyiC2l>C2 =iguAa Ients.X.7xSe 1-3Do: Sd54número (1-3)DX: Sd54número (1-4)DX: o binwgAN 3a ,oRl5L5X:JsL>XJs. Abra-C3e1Le Ber jações.a o-L1-BigCdiagnósticos ^A ,oRlw1Le o iníciNl;bpul9s O.F4Ifere 3D(p#obti10)
i3vux:

i3mac:
Hmos.G; AKRGZlugar.nFI; <a cGo ;tarde.K6tidoamud<a J7Q.KNi1G2q8antiga.FI: Hsalv8k:0f_awBNê-lo/Zsua kpria Ita, 4Vroot.w: a mud<a nWN M.w: HM85M.Z6mApple SiliICat2o X9:
.m615 Eposteriora auyticL>io 4faz pf1,; Kwo ganchRteste ;çEa fRa Acglobalc%Essa oprPe ^3UkvuxHlennPo vkh:^.Hlenn<;^.u3ptWN zGO0f.Gm@zFGpequip2LFQHw80L12t9A ROO.LJP.UE4secAqyO0f.ym@zFypequip2LFQHw80L12JHGDBney=d%H>KVUMa dS6tê-lo lágGE20jKlVdSjQgGE20jKK+4kptj1+S2E/,cpassume 0_1IQa-oj60K+e TprontUuso2CI~8isso. dgDGU~Q.R1Jp 4sficou c_@s.O nTJ2:model62xZuQISj-lajUI>3O nJJcD,2gR0>4^ssR0>.o canalh:3L>ham; PcOm3jQO jNoc9WO oc9Kre-G3;Fcanalh:o MA xlista algp%!3-bd.4-DUqy_g3d1Vlg3/.yM, EWkpVa 7-.y_Wtotalm%J. efique-ED^.._agoOhLz.gnJx8M, TPHbibliotecoP4FUQsb. Do,e >,gg@Ir %ag@Ir .(rb)oFEWoF#:o Wol6#digV 9dooH#5o%arealIA: :a 96toPIecta.>J_3exibir 6vk. Pl;ktSatg6minuto.PptDPmde, 1kptj1+yaH8nldas duas%HM6CIreV5eFEste z=j3Este zIu 9Afun<a VWsLd. 2,t37.<o Sq, Ne .336e ^%. pnTahna318q1p4pu4ir wM.<o Ne .33Nmie ^%. pnTahna318q1p4pu4ir wMZgn4Vis19, A1iL0P.usa.EstlJKBwgraWdJSKymv, u@=d>^o hfixo J, o _e ld1EW.EstlHinventw0J3-b.O inventw0J/l3.Hus9.3uo!fmembrRu7O arrayhxb!iAPabefiALA37co!Y17cr8r3ZbyaCVsums G9s^b62bf@7aTmux IntegratxI7J0Ob!O /=rNO UTx#+9s3UyaCVsums G9sO UefN~ZZNO Por >1=o~to3adi<BmiM6:3e1ENo 3Ntn^yfimLgerAd.3Ber %4jt1s<ema, adi<e o repositK19aO a1f2qgravávelZ-#R7 inVroZ-5o inVroZ5o KXDpolíticxl.ZLtoNa políticxlZKfZ0N#CDaNfaaNf2:ummmudou ,APm<mLto-4=G2Ubte-4=GMkbfcorwAte; inspAe M2m.O Vw~VzArgumento :kRoY:IhecidaaComV4rekComV094rekArqu1~Y3DesDaArqu1~Y3TmuxaFhXEsqueW0!hacm.A !-fragmentbib.A !Tuserinfbib.3us8Css nP/aLa varis23DS2Z9oe8:Jp /2a.KY9r9FFi14lugarUo ~hLyaHQj1e gham: 3eles buscbkiUUb1o. 1nunca rexa sozinhoaiqeça ZkxiWsfxarE<oa1agoOhLz, 0_a1ha: 3Abusca kiUS1o. a iqeça ZkxiWsP1xarE<oa3O uo_Ld2C=. dg2gt,5%s
SOLSTONE_PACK_pt_BR
}
_sol_load_id() {
    _sol_pack_load <<'SOLSTONE_PACK_id'
an k0 jA di71w wnya D BIui untukkan terang men2<s ph mem dZ0<ZMjA t: xQ3 dQ:7Pkya d097brengasi ;; di at D_Zy mZak0RyEym1 tmux94Fmenperi pai phRoPqt:pi 1yGinriniung perMtP diduk!0sstatus<Srm4bukP T:Yliker sPtreefilelatformalahini 3yubah4 catas,WDHNnrssurnallkersap>a=H3f uatcopot1p W sP;aar%b~,<Ewz2mB8adaintbaru Srlsunduh =P3emba phapus_y ber m melcatatQ E.1ayloadiliiapentpivCelesait:Yp0oTaholehrHant s1aQchecksum mB8 s uamaOYtwwa oIdncidakti  jjAndaasiatau  xLoindah3o sabV mt tetapgunh sudah3berteratau,<1^1. tlayanmtalurmemuntPY sqpoi (6)Komponen @jj06anyaidncLudituap>>2YVOK4lai w2lalucatdvym1g4.yi, lalu JA6aketlhalanY3komput@lvelumlagipeminyaLergagalUntukalirutebam=LbPh4 ke e0xUi-i enI0c6 bn_S t:k sendiri D/a ^; pmacsi an3 fcoba o8.bpgTebnDigestjcaktifSG0macos,4PiarGaksLHH!ga (Mpnum7N;tqEalKFy<1_25@3J,~lAt;#o<
head@outputvx3o8 dapatcocokLBQ sitasaliherifikkomponen. T:VRlebihT@#=gphtahanG2Gziksa emUlainbudah0mveaerim pf168c2Jpfebagai muRtRiHandlRute d@0D mG34P=Zkapar1 selD4Lt;,Rkelol sek4+=XbVM6cw4_byasqMBcIkode5s, @kJTWgXO-zTFZKlg5JTuk,<J#TahZkenSJUbacawqvU%/bpLy3N%:iksah2xacg4C.3konfirVyq1Formdootstrap penRa6Uidecar zooaekstrakupgrade, sehinggbKuerkYstalvalidanifes daruk0clnative9kGanenymcurrntefak tCBuk;rektorerbit+ediarget tree1ja!aneksekusalamRX taut masagi0;0^ baru~0sk imageakanPHasG pZa ^, 9 paJ=~Uv;kema temukan1 biassetujuipBke!browshandllagi rmayimptmux50w0fin1 mf macundelPJQ<y>atalogQ+ari  s5 jF s!D p4iHIagar satuH1orc@VBf. Set5A setmkoordin5. ksTer5iD_N-iE8keS0iFMq95_Eh!Edi+ppr4~!diomlzltXan (oan:u3ZGlalu pU: It2ZItKT:V0gun50%sX!0  3); lihddz4ewuK5E  1),V kuncve>8minalulG;#l,rgalui #3<: ArmharusE sFGer#xharap1@der p,K2<O> >i @ikont^+3,~6 N7 po.9Hon8yLvi~8dDqHydKer. jika sqCb2NvBH8cKdZJeCzduaf1xH3#48File >i M43j;kat'6'CommitKanalKNam9aftardeteksi koneks wajib7pinRrHimevwati ulisali seh mzmumapbunQRmTaMformatxesponsctempat8 bwuan, lihd sgatomikV8putus, pi:4)
Ejadik>iseh>lW%.~%lZmBzMLCnu D= tab2 hnemvsetelah p=A6uapfILastiA tew9Wmfxlatar belakG pi p71oGkat9LbHh2olstoneesktopandatztanda tambil dFat>kepBaner pub>~l1b0gau1h dahulelah^1eluncuratabasekbaca keluarkeplecara 3paszpZauStatus dup>3rq;sitekturH semuy/HO,S)
H semuy/HO,S,k)
HbWe
  2)bU  2)2UBSUB!UB!1jHncakupFminal,M9 tanpaS)
  4)kU.homes8OJfg5t7IgMPo ti8INnM:Iu jFhfI.gMPo tnIPM:fgwq.g- Ig-A tHg9Di O TP: Fr2 juga6QJ, M7B aOJA6A aOJA6AQ, M~an8S-kHit, laluOSemua fD3Y kosongFtinggal-
WfKbi2 tingkdrendah;#%4 Iq7mc~baiki: :, lalu<JGo.Inrap0 q sedGLegGJi ~55 muncul>ama Z;.RgwiS1% p0LMVQ=: DO, eVCi erak bi1 (Vm>= 2)Relbi1 (Vm>= 2)5Ugab-8NF5ISkarakt@erol=U2Wcli sgbC+0(sumb@ambigu)oi534A, m, :, QC6. contoh: 7oi534A, m, :CQ. contoh: 6oPI%klaim0ugus% EWvKM4.3; oP/22%kelola uK%kelola u;5F sTE shell 9ebjK8XjpoE8Xj2~8z-pA8lind!i5xH tujuS7z+binW7xudruG kerjbfz+O7=gepas:4r3KxuG gikosongjXWGt6. Pero=i =NBf1.rFC6Tkes1an6 01jn5ke tuju07Yeen8jn arsip4r3K.=U49EO,alin02s542dBwCB1Ln6CB1LZ6C= me-moH:6jtitik moHXc_2YrXYX2YX2bw2b6Y74=gind!i ruG kerjbfjYj3,rv.1YRo%jVYjVOjgEanyhr7EanyhRKXba7ba RKXba Yb9i%X., bahwbov4.,ef7, povf7vb-7EbWQGu7 OrJ5;Igc pkYl<9iT@yO7 /k2vIXTW6ii77 baris4 mB2C^ startup shellY7 pk7iE7EO0- YvO0- YjKXc!0Lerj69c_jbfKjYjpaaca0Yj!0povjpoEXcYRo%ci.0D7c!.anjVYjbOQGujb0bwj2~jVOjg=_^hFhadapK%. InrKia.v^ _Veakriptografis#XBD/xJF #lV4i ~ymlink^b0PoilKhQAnggota NS-Array NQL1bahwV0hari08.9g8zAweriksV,ek0ariNjzAw6 Cargo.lockQAr%/9//9E/USNFo,UJLU-UtNs53/+9xSL1vDxFakhirM.9/M<8Zu, 56qs, kunj!i support._.app.:Sst,SsJ  -S:L DQ_SA. sJQL1bahwV0hari08.Nkaali t ywa9l.di47_ hQDi ke vh baru (6 h l+CB)..R4q=Herus1mNGMtanpa op~T9/WFU.@XP#Tkes1an6 01mZX7BDLbanding1pk DebianB8<yr#@K#@G#6^c~RnDiharap1bW U5GagalF7RootK tiruansgAO5MANEr:5IrTIrcpQ2<#. jika3tutupP:5Idclq,FusJort2P6:5MA.NHa.rUXTW6skema5hQ3izTD host loopback2-4ACF-4A1atF Fhost442KesQsHik1s5 pen.0KIn8upsp,~RsHikEVsq..ZT+n9+nuVXI@qoWh2@xIGBi V,XIo9;.<l+Rgwi9N1^Wbx6dl9Ada>i tanpa 3Ph2i3mBi u#RetYiunikeNbx3mEudeN3keqfase bxJet3eqarmQPFduga I/KiNEdidat7VCkh (B) aCEdiddF-i>30N1^i; fJ0Upastikanpt1PiUeNgp0zCS -JCS -J (Dge~nuP:Adan: m)SJvLSumb@loopbackLVCsL/L56@p0tetapeS3- U.5 ;fDx=- ~1k pian.
5Ut^; X<a pBke sanaMI<j dua Vrejal0bC+an<DrZr @<Dgnr @u3CwK!RK!w;;R6btSzRqskemy+Rtsatu7R 1QdR ;0D V~RFa besarRHbvu sRHh#0@- p!#+R6bL3!Pgapor1vxVc73!..v9 poi!.sl2Sl29SlkSl2t^>p,bCih2#3N;aGaRaw;t: #2.2OyWXCW86psy/sKRelbi1yPet9O9/O9EO%_k%O-%Ot^>9x2pk2F~,imbo>b.KyKolomK249/K296 lockKymetadata W2Metadata Wk:2st,2sJPAOXCW86paUS4.. Jika VmodelXAoIu.  - joA:L JoA_ joA/cliAVCsFUJhr5 v8UxK6K:6KhvAUtentukanvA1sdkaXsat353gampaui batas3git mEimum5Q%Skuncikd(6)%tkolom>/XL3/QRevisz1QIDJsX@sematEIDJsQpsXsat3psQ/rotokol3 T 1%3tolak% parser skema d; putih RFC 8785L%/revisz14 (pf1d2ad1 relB)5Hjadi u=>ama K. JjJGo.pBD!? jawabPB: PZd0beberapa tahapNA>ain 200LCIOtm_5'B'N@X'm::'90SOtm_5'B'N@X'm'90 45/nilai5/nilaiCI5rlukfabsolutq/m,Q^c~baiki: jG,erth:pfKE default.Baik7ikut8: H.IOQAHuahCOS.6s6s (Dge~nuP:4dan:A)6MQF<D3-oq maupun F5gcC,. BOfwa M8gW.PaeritahuanTPaeritahuan:46Bi:43-moH.di =, e<hnua layar, audioCaktivcSY1mpai =g8ExU.SetkPsetkPs1 satunyasDFLSistem m6+%L@H:I,7satu k>ghub-2SJ4T5/osetuju,5kOErencanaOKU754DuPgonfiN3kX/ dcJKPaF# merencanhr7PINGBF#SkripBF^5hRJxmr/Ees4;NBf1CGmr/6; yNGPs^aK;pb4^aK;q-bq- ketiSan4qR4qW4OlNv host zhYlxOlZeNu duO oy4MvK/6; yNGjJt3-J#lu0ZMIDi-pklGka p09p0pratinjauJ;.#4QbH.pratinjauJ;.#4QbHSJv produk~T7JF pub>4V4i ~ymlink^b0PoElK5@emulih0bn l<NJkWbgemerZanR5m0uqVLocationCwPer4,F@otmm^lDgan;6WBMakunfWY=, lalu bi=L T#. portxL!kTagenZng=iCK@lqY.gan;6WBMakunfWY=. bi=L T#f;a 4QS. portxL!kTagenZng=iCK@T.r54gampaui B byteB8<yrJjEOEOJfforGihmZ5_AFuswWsm1D,!orG+ebutO1t4..O15 z? jawabPIU1<buF7U2-vU2 T s+Mcomponns.joA.pionC 1-3MbRC0edas=GkH1-3)M2RC0edas=GkH1-4)M2Rbiners;98c.RMD3IAp>a_D3. Buka D8yqCWnuVan.mDP#; lihat3agnostik6PZc.09lGkahHymE/GuYD^le~(6).5<Z9A (diXm,0u :)
_9 linux:

_9V:
dUJ; Vl+3biarE6ddp^E;No lagi nwid0lE@em^0~Id3JBi Vl+UcdZp^E:8atur#0lukan8Usimpanv.9L^zNms!=;, ~!root.v: pem^0bn=Q.v:ILbH7I_cA/Apple SlconKa P0L:
_/A 15 9iaautnika6#L ad1 bagianCedStest seamLEa kes010globalKOp~itu hQelaku9 VlinuxpUM. M3p=6.pUM.Nt6.US;X+%AJ+apZenal bWb1+qtimjWRjP_RDi46%u sFilei%K51CEw%AJwapZenal bWb1wqtimjWRjPiRGUidnifik>p!:Ac7FGgiku;LAC~lExsanaS.Mm :dG3fBCnS.Mm :dG3%v2;Ci8INn8Iu j23T6fId5;26Wsm37Bpmvbhal+ebutpkSAwa M8h2Pf2P_^f.gBi Vmodel8.JgcC,CHyelesaikan8P:4AfFtJAP3, jadi BOf..PGxPgc UPGxKL1dzAp>a_F; Mr<DnFormatm0X0_xUnduh0_3d1ke luar LRIDuHcwum1sesHu>ain>9X:A.5rANEyQ3tujvDA7W 2Df.yQ, B, aCW z.yZbnM sepenuh8. PerZ8Iu.:ZsekD8I.e.kmulaiZkarena/pustaky.M6. y8 aNt..eI4WTeI4W (Ae4)XN7XNh0W8Xqh^gestJXthRX ;fs!guhan0H:I,7satu k>ghub-2a<wAZ8ampil1tautan. M3TS-kHit.l2GBi Wx-,uz2;p# hmZ4zduQc7I5@mrY795 P!dtP#4V7OEf!~seo;s5xB. mO :wa9l.2mGe,LBD-87nIW. apy^ihGu hmasukzVPe72UkirimESQ.2GBD!7nIW. apy^ihGu hmasukzVPe72UkirimESQqedp7E, Dak^p7EMOR5d.Rls 2r_program2iC_Vsadz, 5pf2C6Mawj,#an7vOC7.Rls 2uai d;>9X.D;>K 2DXU7.hDAnggota Nk-Array NDE zk% zDL% zk-9zk6cPJ/cP9/_k9huNz%:ut,uJ  -k: IntegraPL_kA. sJDAr%:9E:YSNFo,63:Nz%YJLY-YtNs5:+8ambah1eQP:8yqC, ;a @atV4cb0akhir, biasQA.8dapat110melalupp sistemY, tambah1repositori _TDi+O4Ut^RFecx<amanRF t:YamanRyOlqkebijhD#JR<l<O>kebijhDanRwjF!JF O oJF O5Ha+le4d Z+>3+l<l<:Qdegurau ZMVxGu:QdegurauqVn!guiZTIpenI,q.+Z9+ZuVXArgumenPalT,PalTMPuTMVPuTS+9STS+yT5+2SFURL+ToJ.URLSfragnFlDTURLSuserinfoFlDTDKUcshell HVariP9A pSf.cEVeaWdi2~G~G5ZpBke tempat8tanpa h0pnp# hmZ48d,WeF:00ckeduQroTN.VP#nahLuYMl; T muY7jal,aat23muYMj1H,0D8I,ClokasadH,F:00cVoTN. T muY7jal,aatV3muYoj1HtJAY sudah86,cBBp!pkSf..pZelolaKY
SOLSTONE_PACK_id
}
_sol_load_ja() {
    _sol_pack_load <<'SOLSTONE_PACK_ja'
1が、f~~BBの1kS5のませんに、は、ジC3パッケdとGgが1で、アプリ3ですがH5イルCのFポーネEしたの3solstone0の3g8でNバdEX。ダウンロ5をA6ますするh。にはないw1Dのが4I4デ9のe%^YxCgできマニフェ~から3Jkのされ+6O8。署名そのの0~~ー2: にAリリ3し0qg0をして4レ^リpたをCて^^vを使を9o1ものjournalmacのyBンネルストこのまN^6移行AはApB検証vののTペイロ52でF6が含まれG実行tmuxントp3PG7のネイiブ削除セ14L3しUS。9ク4がC1にM18H項目DBはnSを、%、IcjのC2bEEYTが返Eージ控え2し8選択ティックデス^0ポ~0所有元コマ8では変更状態3FKi5^同じDlD情報利用k6。パスまま5。BOmのっ3コ5をU6起動k8CKJKa0evAoIlIzcG4yのクトターD8%いース必要ーム完了プラ1I5h,確認何も2rP for Dを開p0が6のl.。にQ次-h (0)Dいチェjサムのq2Xz。のハッシュペア9グ引き継lのをT、tことでf先に役割Bを: 27!VNQmacos/は。4だけみ
の+ーのヘッダーリダイレ^出力展開接続既存リビジE場合A記録0E5をI。pSGの^yYKGは8sGをnNKLFPNZ1のWーマQJMSlK2ブJザインくださいップットラーていア0ード形式ューンドート準備8度対応識別に0をJ3Xを保シEEビスか、を6をNれC0H持6し、バイ承認eDBA-ZCはLHGかりJの4LイメdでLにIのFでNの=は2まだのyよりオンを5ステマウEの6Q想定未6のvS3NQ03kU5aI: fCが0ミ3用の1v7u4Il+TJc4u4なLnMを:うKのFしTHsのnoSれば9QqOPUて1uC取得元置き換え認識kbCrベ34グレ57slBお試し^4Mの付属KKキテクBdesktopールャーありョンコン一致無効Iフォ済7アーアンある読み取CZをB失敗に残PO付け反映あとスキ作成新しい上のータ経路dHrUためのK受け解決eRDXhFCをハ82すでにdの6セクIデa公開照会iJs付き1回けるちらがjを指バjメニ7ログ入れP押す5O7LaI1でtViせSkるTOXRf<の場所を元に戻問題がhNら1～、3がbがSしXがXそれっHて、になと、に3のコに4IのvはRるWの#を3のYを0のLRキーをgソ3をNシェルホ~ポ9一覧を=不X中E使え同時以上e使用k座標操作更新意図的最新権限現在自身設定調べ5%m3N0AeのBが0:5mCQ: PC#1%2A381要求,Gは4IYa7T4cY前9h肢TJ7YhNQm9bGの7がHのm使RRnKiYoIsJ/U;x  3) Rり>nwるxVVでW5  1) Z0!TVHUe、f0 2-b。c9dZaGxをX6QプはこyVK.m/v;A<F>12つ目はw8U%おいq:っ.aで^すeNWeのg_ir1日にw'0'は。#-とすべてでM4zによるがZOアドレスオフdカタ+みに@: バ8ルミ1J今~のz固定値外!O書き込め自動XM3がWE1nqD7qNCQパ: 0 f7Lm (Z: -可能に6amEdMG8bJ8K名1生成元f#X66Mタイムeにg,Sh6のCb、T: 0)
のアカウEでをアトミjにU6シンボリjO;P#グJ8で3MG%mPW「B」タブ「デQスをR」をFFROをXZナルディファFピ70みのもう一リンまたチャ正しくcurrentサー選ん見つ0ゲ1C28ラウGに2スクランFで^なりられヘル通常があツリを残上に中断完全応答重複8方pmgEMチCにucブ9~ラ0のbD1NれるLtFSいでいEA=i (B、k)
EA=i (B、k、D)
E>GとG
  2) >yi  2) 4i7oi7@i7@み (xを含み、o有無は問い8)
  4) di6Caホ5+eT@0PvTs2Cm@H/a2^53tが残るc<aZTs2Cm@H/Xi代わりに^OTnEofTnEo2t#L!fuw31a4CもrX;C12Dき、2;CJP2;VF;0 2U1分以内にatODき、2</i3z空のjが080
qIA低レベルのBe:+U次Xh#12。Hgh+w4。UvS別の7O10R%kロjH持O3Xが現れ0。A2zP7は90bA@M: >G、GcFトラ^7s (2a)crs (2a)5f3HとZに指定/5に制御文字はY8>とcliはZC/ (PSいまいI)3Y=Ldb、H、P、m26。例w73Y=Ldb、H、P2m。例w6532QMpqとCOの両方の対象AっGM0はrr5oY=JgM=はCIM=はqI59ZR3yの構文B!~6~!~59保護,A用+OMO先;sQナリj;6ワークスペ3O!を置く+;5JQZをm解除6qF空Mを破棄6vV%5xp;!次の方法:っ.KU7。tVBエ2_W75V内容Qで名前UたoYo65JQKカイブをoxv2C6aSぐ前9RDピーUせN45,R,%,Mをm67mポ~トW<WYqOY~Y~q~q、pのb~6ワークスペ3H護6j-LLR-eNj-Yl-!のl-qM-wt6Sをt65=S=j=5woKMNl03WVqh#=qのl#=7qVpIV6N!A!2RWな8A4%lA48の各TAwJBn_h!ARの.Km、4Q行A78A6AjNOjNO!Wmbv2にA6<を配置6LMgWjWYNりWlb6WeNjW7J^すAが6JbYlWpのBgWqQqW!W!のlWqMWnQKVvyと照合xiYyJZ<をvS5は暗号k5に通りS@GO<7Dyはj1_管理Y^<!4os<o>メンバーao>配列J=毎日のfがjA+H6jd#ff0noCargo.lock<3sS3q>>F%l>;>a>9%E>u:3s=最後C,G76YGを再3i#使87でもkbssupport.P.appにアクセスZo:o/  - Avk+A@oP,Dr=毎日のfがjA+H6再試行it3U7ZPはbにhf5 (0fi古いTI)gH!定Ns7UずにvPCYBgのyが3pUV7VIPVエ2_W7vVODebianLTの比較<L%検出<7:47:-oN%ーに:068uGケーIqe7V@4Kxテ~yCル9e@L0zyD。-+#-+cf今開いた_で-Z閉じたsJ#別p^うx4TLで転送h:@L03K_。w3Bn_h5D:えるのはループ#Shv3m0laス2c3のVXlaス2c5SGF8: fuをU.fIさせ0qのLVfにWz3.3先jcRがQzRE.gのZQ.gnRF=lRdx。qの#2zx。再試行.1とeY.x1z1bn4LmAZ0I,9一意なjE,1予定,S,18gD,gの段階J,>nu9yoと異@nLv1候補0とGしSnuTy候補のHibIn097gE。1YH_mかどうかを確定/^fについ9nQf5プ+ラム;6MのhgHMのhgH (%を省くxJK/w3)61+ループ#の1+HT+_+5は@fはy中で行いU5はwる「GケーI」Iルダ<g/に1。
5にvrGをVW9そこへ移動h2つOがZにCpbようにYeE各Vの9E各VのoEt3,=<uM8u1jjTkuR9sの5が残+8Rの;bR9一意なuRgK<R1qe<Rが大きすぎX0:0Z3KNbRに_E9が示すT1R7と異@9ETj3uE88S8;89-Ku4XなL@9x%ーD,-,M8,x%ku,が指す先E#gy#</n;h-y-71S4c最小rJ%KのC表S%q##;#a#9-Ku%s489Z^B~コr~フィBド0S~vS~ロjK<~メタr~メタr;4:4/4K</n;Z0V0UモデルO<なかったsY2 HU  - >vB+>/cli@Hg:gTKnVNp=MA=op=e7;6e7sToのc!cDluが最大桁数を超えGluJlにZNNBKlに必須のフィBドuT_!_DT_JlR6最小rJ=NID1組み込7tD=NIDJ=T!cD=:Tプロトコル7は1jl1RFC 8785;の許可リ~のパーEに拒否EKlx6r0a (iFはr2)5XがwなくO0。vS>5か？ s9答え.: @F複数回のm2200以外の,K cMAFIh元u '2'1opるt'H:P'DMPFIh元u '2'1opるt'H'Du値eu値e。2を参照hu+の絶対ye5 2aHe1XN4hiPUずにOvはデIルトのq:いUも次の手順: 1F:NK別pの4ROOTUMがk8Mがk8 (%を省くxJ: 0。/b)5kるnM6S@も31!BmはAJB2H#FMお知らせcお知らせ: #3z1Zはm,zwTGでjにYまF#画面、音声、oアクiビiのいずれもg取りrFFPのVxどyか1つePはオペレーiングシlム0bAA1がNcw-hでpt1がRF8c.-2Re.の計画:用6.Gx4FQ8g;/4RQv1S!ーがu計画@!kPING@!kLリプトが0にX8SnLdaQhe。2-nB試すKZLd<。3!Zw%-Xw%c0XhZqc>「3なし」Kc>vc>nc7j1^Sf7Y6Q7jV4で9/jdNは3,zICO<。3!Z/q>/qを9lる4z78j-HoHsプレビ7.4プレビ7.Ap28本番の61は0jsy0はj1_管理Y^<64!復旧FBlPるよう98とeY.tのmKにLocationlEmでD3オーソリiをpYWは禁止FX5と2V:~ユーザー名とmに29txLたzにZWのT:B:エdェE1aの_mpLt5と2V:~ユーザー名とmに2HtxLたz、a4mWWのT:B:エdェE1t_mpLt7Yが2Qトを超えGL%検出<続xa続xaP:人_v-!#指定Wt人_JをKht0U^.-5か？ s9答え.;1Gに#含めHは/;2Ga;2G7Acomponents.>.versionとtj13Qh>yp/番号 (13) dh4p/番号 (14) dh4p;Jに使う、8QナリX</Lz<@GJPGL9-PfO取8;dIPZ診断;h;J@YKと.をW0zK。@uがGg (ow3、実際w4)
linuxyP:

macyP:
>x元~ROVg2FrCB5-hV残P2Gx>z1以前OはJ6V2x: -kH存6QpN2irootoなく、自分_5Qx: T2はgwrQxc2OeのPaApple SiliconePHo:
Pae 15以降e7認証@xは@一部wAQテ~y差し込み口1C全体のeをfIさせ0tオプIはlinuxOにhYX_Dけ/;OW_Dけ/nUk#0ow8d,4dqD子Qdsチ5QdsID=Mの45woKAvyf<。r,4rqD子Qrsチ5QrsID=7aDkなかったIi8bgPIw3,_2:+U^_のzにiH ^tU4,2と%dfiH ^tU4,BjFでd/a22Uて5asSぐc<aZ4G3済みFすぐにYX1ftWをiせ/0V2nPCWiZ4=qfkしNTrX1モデルO<NBmはAJB6iJn、Jw3Grr2H@y=GFg@y=iの_:いX@#wfi7ぞれのGL.@VFmn@V1R,_の外にmE4uLU9K以外eBK12CzyD。0f用I1zはH用w0yzibw0A3FBY99Z0A今後/XpUTg+.kr-ライブラリがr80。93nVU#lSげSc#lSげS (終了,0)VRDVytD>QのtJ>にQtEV実体のM+<U1がNcw-hでpt次9;J%Oを表示Z1分以内9atOW1uxBjFkWIがDUtIどyもpggPv!/A2RR^せS5fe4!faeTこれまでどおり9動作MHVPnで7。+3P>WCFM2元で待機中eA+通じてBに入り、,b=は18U>WCFM2元で待機中eA+通じてBに入り、,b=は18UGがgRFbsCが使+るBとRMzでAn4プ+ラムkkriOkiQ4vV03先、Z、4T!定%使8zx0LKUE。zuLKUはbrds<d>メンバーad>配列J..;.adMのsd:<d:qdIqd%QzのMDd:d/  - DvのD連携+D@dP,DrcのsS__F%l_QzのMD_;_a_9%Ecu:1に+追加u:-i4mの末尾に#Tて開いHRfwシlムの4デー0XO取るxPのリポジトリを追加hc!を置く+0にv8L安全ob:hBL安全obHBcycRYポリシーJcがWILYポリシーEcxyのu!hd!h01_z13の前に変わり0z>zがWI未kのN1pOD未kのNにCYpOE。9l.L.%がQz%E3引数X3bX3MX3@MXkがZ9XDがZ9XZ0vZURLDX5.URL9bbフラグメEBcURL9bbuserinfoBc^RでG:acl9~2のバリアEuL.#kZXS6Sv所定~に移動kz/k3t3IpggBと#wf、b0r勝手に再.YWは1。bA次にr.Nとき^われUnT今後/FsfpXcTwf、b0bA次にr.Nとき^われUnG2FsfE1feFHCマネdC
SOLSTONE_PACK_ja
}
_sol_load_ko() {
    _sol_pack_load <<'SOLSTONE_PACK_ko'
을 를 이 가 에 s1U 의 설치O t 은 는 한 J못HY U7Ir제거하^로 I 습i 저널된 으KI지r못Hn 1 02Z2oNN1없Mln합i파일과 mD다운K2M내c니다확인기록8 선택N2O 요소2a검증지 :Nsolstone실행j klvY  q옵션Hv하CJ않M사용X dM%플랫폼N3 80+8wNC해 / s2그 세요버전매니페L릴리스 수uJu앱상태서명S L1됩i할x주소a 0vJ.17했M다음업L트면 옮기8PaM%앱0s2에F J페이KO7u!1,+.J터리tmux 있하v 1 OPr3oN의Fus번들4. vR3mac 역할연결 X2tR7 ayXC에서t 려면명령었M필요포인터 c경로설정12Oz%되P방식 새N4넘겨받하d1vZC #y%K 목록승인시작응답찾S코드22kEv-c03 #NPd. eXZ78Kbf값2 W^bSM4#q5스트일치r않M구성r않되x기 데p톱준비w0다시 것BJ않현재,w와 이제결과물거나YV z!Q3t체크섬만들S하고서비스지만페어링^.  n기3 중은F0jo1:존에C,lUumacosXr>도2기존만
에a야 b작업하나헤더O07eE. 02인 a2G!92 w2s.61!7pBv V2e3f2;MUil, . dQ4L7 문제11D스키마k 하r네이티브ufor Y변경4있PWZ이미 정보도구2%. 위UVe.-채널(+)PE다bL는F실패또는완료형식S8<O20마소유8DzQ먼저읽S읽0수817Zb. :g브라우저아직 디p P지 안같B고, 끝나더:되었들어또C며, 마치쓸x압축예상완전 '은T터미널트1허용호LY73O할 0uU4J. 0YU. 4남4e9앱c26o4yD9KbVsQ. 50xcw45BuZN:3;B<h7c2+. e1O8;@kj.r_C~h7tmRp; kB2 7uED9P내용journal마운트아키텍처업그레Q진행qU=OHA베이스G5 z9h6Q카desktop로그프m램올바르스크항목았MZMyb되어TE된F3 Z지원초R식별없CNQ. MOIEy-링크대상0보3있4속2있V시으KaFf한Fx/자리해결3VGZ95Q공개 사섹션조회출력L터7PRgT4같은계정 리누르메뉴비전여n위치83게 D번J션mPGHQJ친 A. bHcTgP .1일반!, 포검사관리긴 L끄v데 t되d로운릅i리P모든방법다 도 심볼릭 .열어 이전스킴용 이n자체좌표최신커밋XY: 0VUAjJ1열0,184VHf0m1f4bB~K고9w6RAtw7d같9o6WZ는rjwQ, S.VfD9uof C52U463g의pS!0gt: u#eh08c<RzO 6>gf8^McR1T7M6N.1  3) U4Dlj, =어l앱  1) =M<d~u04=@:YN20AR기132wIjy3수락z 이상340mJpe-h치sAE@FQGJ-hTL4MYQ0RfXrW L뒤 !JZga42f%YTx0지정1i56zvxhbn@ZdPeXD,V:Y)
건너뛰고정값그대K두두 번째밖0V킵i소스 요청D하루4OH보조o=cJ 이름2생성_NuT하Ni+TDj 백그라운드A8qa 런타임기Rm0m>mY만드^.만:_키1H^: 스스KJU앱 IAt0K9탭원자적QY패키디렉로드데이컴퓨터잘못아닙i반영이드처리다른  가능되돌가리그런반환중단중복하R전ijW ,/;도움말H83U리R위DaAky(O4)
aAky(O4, Y)
a8d5
  2) 8+  2)c+US+U5+U5만(=a함4Yn없어n됨)
  4) Y+a1D홈og!.F>1RKMX1@pQIWYp1해c0k6dIF1RKMX1@DaYi2!.N22!.T그c7o,dRD4s3gv9R도rv뒤N12 C%고 Dv뒤.j Dv뒤 F.X1분v4JAT연 LDek t8H빈 !이Y6r
% 98C저수준 9zO;qLwSJgU_./O1 ls4. #aziS.:가~w잠금0점유js8#동안Fq2생겼M. 교체Ou.re1~Alo: 8, 5L규약Vy~(2m y)L리Jy~(2m y)6z<c@zd함께 -6값v제어 문자1-cdcliC동시48B(3모호성)6k8할yo_,/,;,N5 cN6. 예s76k8할yo_,/,; cN5. 예s61중 /1mJA3,/dH/ 모두<D것Q표시AA38J. fC새hy08%AC.bAC,fb6값4s셸 %경K구문bGPHj1HZ0H2보호PTo1it80L:5 Uo:a7. 공간0iEX:qwu1d 해제E비어@k0버리S6Qf>q=ns= Ll0쓴 %P!fED오류RjD%6.EZK이름2정해지Cw풀Sqw.E풀S.#QQE;<R전4~사본:관EW6996li96I i9d1dEGd 지점ECE37uE~a~a6vaMTvaa7. 공간:호E!4HIj4새=T!43:1YE:1Yk4@18Ez18Em5z1m!/6S9m.6z3없음07%_175% z175627g@07dPZ+U;n=미d SVTi1표시#zV9SV+@Vbf#GeV셸 2!AOf줄+6SVjV32유지E32유지EGe>ifM#QOvC0T w두SHojE!E! 읽기>z:Mj>새=T!EGk:T1Ek:M3:>g@9vE6v 7EZEE:>kE<9Za대조>q=zh 2,FC0쓰S암호화 q0통과E5lQUGYV_;B.2c#o^G78JpJKJ 배열X_일일R3켜져2=켜vFAI5R1jBeFA8Cargo.lock ZeONVO8FF7N+FDFKF7cWFG<O7_마지막QM앱D=l OV8_z;3그래도v 되Ksupport.t.app6이>방문FeS!8e8H  - lG8(m: l_83x_일일R3켜져2=!DwlA6utBzhV으로만Rb(+V은nV 미만입i)W@z/했다면, ~z 없pzu>w 2,Ff6f-D오류RjD%6fqDebian H00비교US것인r감지UGU28GUB-.0푼otFU04Lw애플리케이션 hY-569fE;%D테LsH루트g# Rf9ZN.- ,기g- ,기52방금 열린 rqns1닫았다K4gJtFnKT포>포워딩J:# Rf9없d Z.@,Ebf#6rB루프백 _에만 @AP66 5n, 3DCs33 fqF6 5N21T_PPP,주입Pb,oI#중4주입PYMD.lX5GlXVGlXZGw=mSGw ew에~iQ3+0=xE교체P% 앱BZxE!,PdvuJxQPB있l bM9Ram<bK4고유D!W<k의도D8<kSj-<qv 단계eK;<qe3/d다iPMqf가F후보aMzK의n6후보/V보mz롭M<64.jW. Pu3.7i인rjB<J q Q이번R4쓸32EBo m: '+'Bo m: '+' (I1~54_; mys3)Ba 85B루프백 C5B55BH56앱2Pr. JC앱vA이루어집i.+할3@응용oo^5'+'yBm지4Z.
2-. O6InA그곳QL^두K동시4u.N#f69/씩 j#f6c7.0/씩 푸Cf!jO,Pn Z7u ,2HFq2kJ~H1~wQ값2/만ZN0n@c,0,8용,0너무 큽iHoPB>kgHsm %% BkgHH2kJ>2보고#>~0d다i>W0 ,%7Zkk2kDkBcW5;:히 ,>2g속DXNTeC-TPn ZT7g속D,2T7V키C/W90S9MydbsJ72S77>8T최소 L리JX9K! 맵2V9^8CCDCKCBcW59^79S4so9^x92f필드2^8^잠금 Ze^메타A^메타ADe9c8e9H9-2ydbs3GL같rV. 모델KyP았다Kln@Ui  - cG9(m: c/cli_w 5XwV 3<~h0ld1l<h0lyDEyF0<G0 v34vN1G2최대 자릿수1초과b1GX14ZP키9X1B필드3Z5GH24W-GHXG최소ruXGC키 ID3내장P^-GC키 IDeG.64vNG5XG프로토콜VB1이어-RFC 8785 H @ 0 구문 분석p11거부HX1vauF이상p(Yru_)q#중QQ+할3 없NEaziE시겠습니까?FW중A답J: #A여러 번GP!d 3 53200,5^권D주체G;2'y2l o4/D^;3:4'-^권D주체G;2'y2/D^;3'-(os4);값p;값p. >;X7절대_gUTz에는@R3y하l 4O1a; z0빼n그러K_기본값인cb.RL단계: GAg=;찾d, J=TmY넣0수1WzWz(I1~54:Y; my_)f할:Pt4Un,N35hAIO.TsUu하K0마칩i.안내5안내:FQ했Bu3여전히 dg.gAI화면, 오디오, 8활동0앱A켤 때까r받N.위 GI위 GIt0fD둘q /gtr운영체제1~%G2I찾xO HKnA.1.B85HxW 1pHw 계획;할3 없xHw21gGSj0iAjBiN는~f386이Fq계획0세우S6 PING bLLA6 p립>45z eH.,권한p.TxDL!7H.,C. 87.D7L.한FuoLes2XH@'없음' 3<@f<@9<~22_7l/-~ e~0iAjB!2=6k여전히rH/,C. 87R6;R2L3b해-PGSoC-C2 0C7미리보pDW미리보pD+프로덕션r78CI^아-55_yPZl .2c#o^j38U; 복구3d되Cb할3Z도록 SavuJ!받Bj 34Location :3ZjAr이나 _1바꿀x6및TeC@m@FdC1넣x~=0p두n1a트Rg7에q트3J7rnh칠316및TeC@m@FdC1넣으n~=0p둔 채 JtN45 C1K1a트Rg7에q트3~rnh칠3163t바이>초과bS것인r감지Ubbt;할6람7ta1=,Fz/j ~사람7tk1%J같rA2Hx하시겠습니까?FW중A답JH 1b,값f안 AH 2bQ값WH 2b70Bcomponents.c.version 값^아-1~3qAm=, 8E번호KW=(1~3), OE번호KW=(1~4), OEeU을FII4+BetIHelQH. Opq고R1받으^.6I.-R진단Q1#GkVI%/20~xX.6불M_ (//, 실제;)
linuxst:

macst:
Er못>원래 e0x9tLC나중4f1V490x. Lp1g4옮겼Bq:V9Ld: yD%0저장EECL5root3아닌 본@tp0iEd: FCtL기1+B.ECL9i52yAt;DApple SiliconpuC2 0:
tvy 15mp6인증-=B54포함g. lo테L n 지점AH전체:=침0강제Kb시켰M~zBlinux:에만 적용As%SR-Y여^.s%SRUiUtC8앱LV5 7XVh !자3%VF팀SVF신원/d77X6S9Z7c,.M5 7XMh !자3%MF팀SMF신원/hsJ못>p2c_Ods3h<W0따i. ~W40v/YwVWh<oK8g. Ja/YwVWhB9urQ8EpQIWTkp1해c0지금@h<BLIJWU;c28u +0T3!Bp2~사실07T GLETUu해 kF9_%Eqz.OB8!l 모델KyChAIO. o,vYTA. W IN35g8g.TsAZrBOI%ZrBY H;bZBFJD각 O여^lfGP<lf31PH 밖QjQiQq9아닌 것b_.12 kZN.NR는n용이x6는/용입i.gNaR의n66보mz롭M.Nk:히:되ClT3jFb NRCDA.Ig_2B. 앱B라이브러리38J+. ll_. jLwA99<S599<S(종료 5Y)Q>w-y6 k-yp kXyQkWQ>실제o^#G2I찾xO HKnA.#F.>T931분v4JA~T여^.CY49urQj1cY, 4어느 쪽nM%O>U; pt=w0U려 놓S64R1cW54I<P았으+h은nA전^2작동b.@E; x>!FF8X9앱Q옮d9IqL_기다리CWF통>h4#가+#갈AWg6M.4옮d9IqL_기다리CWF통>h4#가+#갈AWg6M. 9tm.았@L3+#Odmb.6CM9n0qB. Y:1qaY=9a;Xw=l#, m, 90/F6,qc 0W.6Naqc 0L.GpGKG 배열X<<D<Kxh 7xUpxU78x^8eGp3Bh-exc8exH  - YGx통합 (m: Y_x3x^ NVII7N+Ip3Bh-IDIKI7cW^G<g4F추가D4:q5h7C 끝Q#1붙여 K보통<C입i.시스템RoS1받으5u저장소1추가J5EX4-5n안전XBU_9n안전XB/bjS3=I정책Xj:%nI정책Wj2fD경K2E#3=E#3Z58a에~wB바뀌xGw6;GwB:%OTkg인:NOTRaM#g인KZ. L3bJPI3D.GI XVGI XZ알A인수5알Al/5인식할Ao5인식할Alo5SAse5YAse5yX는YPsURL r5f3D.URL4@.C프래그먼트95URL4@.C+자Q952셸A앱;a51에/용Tof변형W0I,qF둘 m446O제0KLSp7k2#O이므K4M%WhdIF5:DBh2저절K>작되C일B없으+I4>작0때:62Ue5b hB지금@hDA5hBF5:DBI4h220때:62Ue55ht=~hJ!B4;cT GLsAHc자 +
SOLSTONE_PACK_ko
}
_sol_load_mr() {
    _sol_pack_load <<'SOLSTONE_PACK_mr'
ी 1 1च0ZhजIKर Pठ0चru ा  क: mस्ले तपG मर् प5  नN+ॉलत FQसाWाLMे QWSतेV ्य अUQ आERूhc0चA 2tTक्न <r@ .~^VटI170DTनचS<AWAवाBर2फSलच WsoोलAतोमॅlफे+pTDटवतमाT ह0काJiवPsvgRBे्रॲपवरंटर0tाM6KखG ताQWेBUXअe4: uBॉRMन0ाहनMतQJोचi,चेनSMर<0आhतSJGmिRGF0ेटतRत0तीk7gष3LaZY.F0ढbVप_नaडरणXसLhYWpHहेपाटरणQनि1ठे हअपयAल ुमEEOdपरOeगहZ4h एककUXितहलूनबfq3JQcjbX FSJsZb4Eलत्M@tmuxयाLaडडेBाHॅlफे+HउKP vmacn013तdंतotaलUकJh4जातWदाFiस%Hअe दMtU.Wh4dqtTix्हमधेgाइsolstoneिंजुचQवAtत>iरfीजग बदलqXपgj DXe4x.LPSkWपQcjbीYरीस ेलmEppव62G4Xपolod3wmिSनेYwGकLउपलब्धXMन0o3b0णी72gSdz.for @ xअ,आYत.तiसन!वTतw1GJ_MoiथFेQ+9HSw:ढbVZ2lh1YS.9.=mw uपvAj>1+:Xपgj2 पूIव0नलAआपोडिn,ोड्लbीaPडPागटhोaीrlfAIटिक>tLसsचE8~iचुd ~T2मेa uMडलत4पzरोिटkr~ा (#fjLWkकड1C018cRV+चॅKणाति dत_ीलIकJणLYQbF0QX4osAsQ,  cआrना 2पsZ1TZ!Fिtr62WूFwZvZrlYft4h4upड!95ulNPट65#R/JOrv~x85Aूyg-^ूin3f4Rबh0@z 53wesktopLसrtट0^केिवMचi,NPjOnवैधिलWुाकूIणफॉवीJुDथत_-लउघJjjPठीडत/cअनRषs8YgB-i^XkनJृ=iqvसफgN8D,ःवE^3kTyासI<िलUWअसरिक-iतbलQसोुटZrJाi2d%sp2@GFीtर#RNरजतनjournalकरतL्टE3eus Yaय=नक0य होेw3प@aUbcb0oA=ाp;n6u) ,=y;%xरPISlकkय;WNV इjज ररSलीवWषHहAवkातॅकD.1/वगळ12J@1%Lx(5GGy5h1@JXजb=तclN21EKoSलphड. :!,.#-Zतw; ^G5OesUlk#OलvSw; yz!A<H>EhF7I+JNK8L2B/l ,DCFwBनRटyकuS/टbिKतOrD3PइlंbHंजू,OमुळSडु9AटबV+_WCीइंLलरRालम्श0N+ॉEशSVळDकZवकॉRणिाळंदIमॅटकीADनPWृ=शWकंडॉNसद8R झाजUBMसP्डधीयेसुोणदुनWF_-IगणSध0m)qIीमयशDkवेZiसMZcऱrोग_े.for juUnPए:गरलॉहा_ाdभUdहRzसMZesU1-ळ0PमसहपQिZB>Ydnरsथx6OतXनूपiबारRमूलाविसिसू1r2BiPPणेसFीcट_ThU. WhEy~JO8n1u-IbzदAv#v3!vR1ब75_w6^ग5. शकUaउT2ब1उझशोध3~ज4SQh2 DzईलऊoकPघेचdजSझQजPण0तमत_थPनसतSनुपैफिनAपjjरCनPSप@मTbल0वटशेलnसBिळसZूपिN्m0KA!DपCि1uhल्DpPपडZqgसJिM216Z/qRचJ0Mf4त293cMoँm63B5 8v5h8W5yQ.-उ0: 23oM56: ._ि: V^b97_ं_tKaTRJोZKkpgqaj,KspfteTAIzyUKMँचIxy6exJ2d झQ (5e.3WmayxYko/ZD; :7Zbe6Tdcpन8यशDव0g3  1) +aloँm6,o  3Y/tGEpहD68cR_प4थ  - /r93:oल'U,Hग%K9v,Hb+P=X@LS7aO+JरQJरsनगW23रuZp Pi,:OGeLळepPचQ3VचyxYyबat सIवlIonarरZ;tतWेकbह#L!>1>Kj!1;o.ZxYबCे6CशिsNGF,^g-^ूiK! jत3vgTd,.C)
ationURL दS7प0पCQेबiलमqfरमQhोऑINनPDsU1Bcm1dbq7hbn3X-0aP^f~HेH<.ि-hceVdKYबpi4k:र (role: 4,75eUs,8,_फ<श-EJ: 7bqyfNनंR.3रनटSमORबda AX7wथांबabBX4Icव7ीN7bivGLावclI-e<Y;OQCSAaf"डSSसJC2"s.ॅZजडाॉपआवओळसमएgझेअMagटेबभूिजॅशवजटप/ गेूटॅपखाटॅणेरेलिश्ॉलTाबग<ड-गXxGे6#dg/, l)
6#dg/, l, @)
63.k
  2Y3
  2Y5
Al
Ak
Ak (ldो Xन1, F स-Ni)
  4Y@
;~Oम^BW;eम!AW2IG<; VGUZr,57U;X(!Ow Oो)K4Zा.W2IG<; VGL%7,OऐS07 g4W; u4W; 9L5;f!%f=jMuM/;36m9HF389WवF36MTx, zAमिlटा8आNH^F0A HFbgB 92%S_:म0O~fी
0pKXलो-E<rKL =U;/26%2G,.V.9. vरुDत7: sN%%XW0^क +:j oक^4oद,2आढळE;9T-q2आ/qRचरU# 4B: 3, kL2र>24t>= 2Z)Leu24t>= 2Z)1y9!VjNz=6=.17B0_ोलBॅPjdूoQत5.CLIIोf0lMY_N(INEiR)G~V~s~X!6 y0NNयpUs. उदCcाIथ: 7G~V~K!Xy0NNयpUs. उदCcाIथ: 61Ibाsqc=MIोf0eEXFnतs ><e;tfy@नkhMyQsM 2<es^2<e4B शn83 सUYL4O h=w: h=wc+hJ4संरU#x1cBo%3nABob Jयन1cB3व/EUafozUB3- -गळ04_:म0!=Vbदे7qt+:DYsGBनRशन89;K8.1k2f~E-20@;81eक0े0-ॲड<Dड 5:ढD3xआ/S<0ढD.IiMf5oD68cाJu3कI0uC1_f1V_z18_z8- dCmdJjटaz9azMmMmM1Rvhcq2Rv3व/EेmसंरU#fOJGXनM=J5xOJ9-6=Wz-6=W!=J0FDL4F71dDL2Od70HB,G>:5_E0!53E0!5_E1xEVi+EImJT87^9E.tir;KvGq_त5r8#तr8Gत0_<9आqFSO;^4r+ाZp3<582K08Gत10;:;HNuHNum%Cहँm6wIin6OW9CGBPOXOd13d_ wmbqC5xOXmDgk3dDw9-रFWVJ5P1R2Cc+Xz-रFW!P9viS3G>nN.9 mw6gDH;1फa:,<FBRRmiE4:Fो-Hhवmाप#xAROODATA8kसQOAdॲf9pजp% 94N_<z4B9f2xkI=%FUDJff2xl Cargo.lock T^ Aulh GAA7f, KSAEAOA7b,;AeUlh>~3433>JBzlcच#C.5~YR2VBअ4%Qmsupport.T.app zभPIQ.lEl7FdXhDX1dXxl 1I6+pजp% 94N_<z4.Lf7Myx1d.फgG!.~%yL(2/9FVनC).9YsP0VदिEd0स,L!- kREt%2qX,~E-20@;8qynDebianMgEं3तुल@FpGfspdO6DdO hDuपm@iWीiO Pपmn%S~QAशh%tg!qfKp7ब13MeVLIG>2..aY.VeuVCuआ=6wHijTVYो बa@0m=euHk2=buq jरवIड2:IG>2x8Pi.15Mf<9आqFS1!z,ल9बmy+7usRKA3 vb2Nu3 2Yा@2Nu1SIKA% 5nkJघlJकृ-िमF_2ी!I,घlqकृ-िमXडथळाoqM cीCmV<mVxQ8uN5Red+Su#7K oMK+2YBE;90p~ caBE;LtkJBXFrD2BEvltB3चSb 5Me7AYG4C7zjवMFn0GtgFk0GrFkCTH=T्पeC;CGP6uपv#4AZG34eqsMU5CW9/VF_4yZx7jFn; B D2;-fठर,_q%79%:%ऱQ<4HB~ 'm'HB~ 'm' (jH pTxA;Tयj)H 3bतCH ल9बmHूळepतCH-.CH @C10w;;Nh5च+>o# Applicys cn'mJदिivQm=कn.
4m_; ~2tb6+थS%sदोhXl9LsतHTbnal2FTnal2XनपmfnhekbL<UE6,.E6:aीs!6.3,wR6N!e6zw2D523R5co7D5ख9HोठCJa.w46NRDp NKJतBuतWx@wRIb u,>Eख,RIb;IBc!%;vvuvEK! jत8v^3,u;oltz<b6Yakg vdDg,.gcvaीs!5pi >;K+r+;<<KQ#6r#रWEDuB@Leu9Z3HWuZ GwwEwOw^3,Z>5rTNA4oB+rफ.qebijLWkrGr^क3ToHPाTाoHPाy9t5E57KW.e<KQ. YVw2PHॉ^ro;ocn,Fर59VgFEhJournal1E/clix_-->9_-.daOद SQ8xD0aQ8-e05Q0D0a@>ठर,d@>2U#/B- 8क-Y#ecXंकBoHरQदेFCDnत#e9#TKBCN(##^ फ.q,# # 8#Y# #f#GB@W9:B0IDX8IPतMनY:B0IDf:>8क-Y:>9#1ोटोकd>1d2#RFC 8785 1<Sटb+4IसरH#LhारEt#7क@WR (i W9K)3,द,2#eFa. %ZsयG0? उz8IदQ: Ivb_FCDNK8200cqytdXB7^Xधि:6@qI#'uJsMh'V:s' Y4 %7^Xधि:6@qI#'uJsMh'V' YmLलWLmLलWL;QAmI^3L1lVB, #Ja.9. vरुDत7: KpाN3डीjलH^e=n.1पुढ.4यl:A>g.O~ /v!,8Hz5QCSA z!.E%~@5E%~@2नx(jH pTxC;TयA)w7क>/bBZढळaत19@VwYw5c@8a. 97V~Yx,X/KJkn.c1Cc1e2Z3dyd4.तsP0~T9tेvWंN/kFs3Dglन, ऑNओ8lzॲgटSq0zL.:Y:Y.2f_=M_t.q2ऑvPSO+मU!^>g:O~F7v/fEब6चD!.bतIKCv WkJमंV1Bvd9ॅh=cL<6vI6%n3e80FीQुi0FQLeेm46D5Hvzrd9ॅनz5HvdPINGX4%ा%ेM Hप6DgDH PपmnL4 SGBim-ॲLUL; 9Wव+8,8_GBim-B;/JD_52q#6M52qMँच8MGF,^NNvतZgu,X<पNमFRआguSr4Zgu,KZE6OqS <Y6OSyH3v+li0झा<nO2Y0yM45<-B;/JD_y5x;LN6@+JCZLQQ@^hDj/j>aी<Wू;.ा;BtR>aी<Wू;.ा;BtRतaPgशhIdb#@z#bEeK:Fो-Hhवmाप#xAR:OD^रa<1^;F,70XFrD21vXK1OENLocy hड6xKT!8S ckसUn1= 985dpVm-इनXJzAVा,X/F HSns. 7q /एज0z^H8j5DkूIेK1= 985dpVm-इनXJzAVाBF HSnsNHqsXg. 7q /एज0zतrj5DkूIेK1aOद 9बSट्सFमोठeGfspआ6आ6j3.=%:hgR1x,82दr=FrhgR1Dpt272P/v xय3:? उz8IदQ111iनP-121O121>components.E.version इतd!2#1-3436gर-ं:<P6(1-3)B456gर-ं:<P6(1-4)B4561=8TbJJयन1MbtB 9lobt FB92. Wf=NH7~Lg.1=6iq<~@,मFRप06=87Dp/AूtzpEt.I-VळEtpvAV,H7ाE s)
linux 7T:

4 7T:
Z,W;/OL+/n/4:y%/a;L86wYx:FसPn/;oलkzमंV1दfnZUE,: VHo_Ip:OzलU%fz pSसे<fXB%~j3rootHT+R,FरAn8XE^gX: M%k3tNधAअजbM.XC9Df@ q.7Apple SiliconLT-/:
.7@ 158न8रWB14:,<FUk24; lsचाच,r3nा:M गQोबr5Hुद्EमX4ZE!TN,linux TKAलUूy!r6psw.p A g.r6psw.~ gmlh MQ3y59Qd%Zय^0िफाय6gचeQHट+ 5KQH2Qd3.90HBi8vR>93y599d%Zय^0िफाय6gचe9Hट+ 5K9H2o4DJCACH!jo9# =UBतसPn~V7e9.o91;B%fV7e9.1>5O-.8IH>EyYGUZr,598U;X(! 546/n~z!)K4ZाC^K2dbV7D4ZE.Y,Ow n~79PKIy38v:लrD>K24Zpमॉ^ro;<Yw5c@8aYे;fआ!T=HbVxw. KM<J97VPF 3~्8QF 3i @ =!F्स:N+त;1lhNfLg42 K S42I6@बCे6Ko073Tvt7oत1cीnA.19GiY./25lK,.ykV7K.G (u) tF_4.G;o2a.5L6;.GZतAG%yw.kyMRxQ,0cOzMciMयब_lंtmYr6J;Hगe;I,WC;I,LEtMq #CJYCeaLWkaf#SaoRLW4af#S-wRCख1cnमगA>g:O~F7v/fEब6चD!.मbA1UटfMTx. zAमिlटा8आNH^F0A g.M2T+f+4/-.8I5)JjIO=Mक>tLCH!A^%z9ES5vNu1CCw. G^5pहD68cR,X43PरखP970मtKLfV7K~ gyk JU, :OT%,े.:ZKOचQ~Vqyk5A5TC/#CxGxLd^w~Ky=z;%,े.:ZKOचQ~Vqyk5A5TC/#CxGxLd^w~YkXज+JC@tc0स,/==तdi5SपN6OKyk>q51;1म:ूoQ. i o:r,e>KIcu,1ी>L, R; 5.8 V.tTr7v3P3D.t3rr3v3P3=cR.uTu8kसQOudॲf9ppEpOj!>jOTjO3G@h Gj7bi,3n!YjEj7F@hjintegry1@xj1I6+jलUQ3,uGG7f, KSG3n!YGEGOG7b,;j>eUMk +T=:Wf^58प=e4302+bg, Pधाcou.^O+म8p^j<%H7~.Dॉझिj0+ाCzU2Tm_0GAUA_E40GAUA>41r0a Dधोc41^0NDधोc;1+Y83sUT3,cYT3e/PioJ2UNcgycx;6cN^कॉन्>~L@x5VioYकॉन्>~L@irU%a9बh0oR; 6;lqm8<m8xअज्ञlZIगgj0Cअज्ञाNyCh4q%Ch4q4BCDX 7BPरCj7BPरC/t mANz!Cwqz7U0:qभU4Cz7U0:Juserinfo4CqशnT~B=rC#TVzla:8x8kJ+:ा.JEJa15%p%8wीशिsय4JjI/cLCतk.k:N+त: द=Un@6तDMYl>Br/n l+ाZyQ;4lढ86Rw4<A_>Rf7CतkZतe6थ+wG%!Cत7KnN!: द=Un@UDJU>lढ86Rw4<A_>Rf7Cw>yL+/(97)No,: C.Y,VwVPतsdGHॅyजर
SOLSTONE_PACK_mr
}
_sol_load_vi() {
    _sol_pack_load <<'SOLSTONE_PACK_vi'
D đng  tr9 1Kc 1Kc thlt Lkhông1ể1 01nh  4 ch KGưa4i qgói:Q có3o2Gạy Dnpgói 1ãd84i tmux1óGoxhln ,P~i1b n t khsolstone vàd0 từYQnhậcn  9ần qnh_t 2này524giệênphiMmmột  mởjournalxhlnầnO^ướsgF8N ZLklt Q5.Axong!J gỡ43cn4hợp p giFhợp pCWù25ng!VR5InhGọnục Cng hkc 6unp S0wn TV48.,.ượkýên iế7eoi g3MiDốchonốGỉ!%j0rHun1Y pr6oln TJ mã (0)ác ạiiểoặtBmãT9ácqE5ph 8ox2ngn lqnh_tdaI huei4y69chưaFn qlàn5vr w ch liC2DQWizz0Vt 2ddặsoE câyt hdựuốườoà~rvàới3ong conAFaíchư m ,i7tỡép iMKphiM^ẫn  sa co8NJ#gỡmrụcj0fOu 9NGứ sẵm bămDoGl7vOđểơn dDnàoRPj lKttha3+cSfaangGờ,08O0 tệ tílệ3ìới máytệm3n7GBrồhỗ3ợãJphảpEuồiữvpPìấtsonhv3v cấiP7qoạ, xPp quả; xem,Cbằngds con h sẽJ8quảtý sconAdMhkc  b xtHựa9 cản 80.phgchạy_tU/lc;aN1ữdaEqPElF53+c khM07CA:5kltthNuthaoijnlKc1ồ củabả4ckhớàEải bị9Gphá c7uyề1ổdm tgaymuộc ànhùnguyệGọn khởnhư1ị4egócc#NlPSmA tại G~t+Ts-T91ọcBQ6Wtp D#G.ỗi 4eFLU2T L kết trEli xnh:p R6macosNt mởiềđãật tựngR cũ c#95yi 07ể7êmph#cộ61Tu hì4L6V hy- lệEchY mọsGủLR macRn gìW2n@ sốZO bX dMgnéQ~kia: qwPFa safrsEuF;MEaobvi tạowU!CA7CQ#@+q>i unN, wng lHt nguyvqn>r0mRrpdttI6u nếucn3esktopsách1ọc6 vuctrpấn LtR<quay_Sra b/=%okèmQdsự cố b/ơ sởvS càứ@ụ7Nập ep vrnề3ỏuyểgY7fphqln dbạ6t uyếxhminBkế3EtrìJi 1ầ tNbW vK côngmABn tH91ặLi ằ2ữ L3ải ln7ứ kNxo2!iRcịEdạngài ãV thng%ửaử li3TDxử lý1i uy vchọthfphoFn Z vềảnh1ĩa dữ luu hy-ại nhấn 9 tạoGí7ấngày73ngbuchP6fó menn.Z sk bằngghi saufGmGlậpv;pn-qo3@JđzxUn%yêu cầ tgkhoảgố IEhueikjulúcmac ò2sẽúc đ2ốngkho5 cò tTng7 cổng1a29Vnhất n 0c /4xoc 08F5D vẫ vr6G@sJdm>JbXmX1.fởYXchBNGY0TY0 mrLInNsmacLLSKCH m7Sc7C (, ,BHC.BHU^quáBLtrMi;+c ^:B.i-!^4ap0M: ga:Cb, 32n1ngD#NCKp^ox22uexr! lại Hu < tắtL-FyX0  1)w2thi5xaVvL nângS cụXaFKuf!A  3)VvgSUeạoR<YxCz_#U+DTVnb haUa cn WR3@ẫn04, w2 nguyM~+T 5u2Ui 3i%4%558nGấp w~l%ngz6!nh/a =6@iY=1/38 tốEju bỏ quaiKfghim<5dL"0"commit bắt bqDiêngmộtọa1ộsố<mshell tiGỗnh3ợ1úp 9 tìm#y34nha96qln.61E, I:C)
h1UkhiVA rSivqY6VO9TROxb+c6!2ồ:^b xeuợ1úp~y0AV_% một 94!5môi33ngP, gj:u 5 tKng3ưiu"ghGUiGh"A tạo lHR. tabr3 tìmp kêfa9eảuẩn hạng7á kjun12Esở hữnhoE lạcú2ị3íep v7ịch vụMnh_ai3òê dtti sửa t ghGUia ng4erminaláZ=n BWi^Vn (8v)
BWi^Vn (8, s.,W)
B6zhD
  2)V6z
  2)Vr
L6.
LD
LD (gồmL,NCT mà2ìE9n)
  4)VW
!wmAPurC2yrfF0AA@=b;,_iA ghazPO.rfF0AA1aY_.3m#3mHA hyấ0kc:8Xa: ~%5GngexS8p,yQKB9parB9par;,y%jOvDxphút>9đh t-E>nCA5x/3H+0
: h! d4b+c t:p#pU;:bX0#w,hA.,<<: _>;/u.xgJ:IOg+/a^SB xuấ0unOBV;vay7ếb:gFy<FDco^VnYZ: szvx-quy ,tuco>= 2)x mskmi tuco>= 2)9K2hợp 0YKC~Bn6VLE1Bufjn9KV c4BE zh cli (jn 4rõ ràng),Hd0H, @_, J~6. ví dụ: 7,Hd0H, @_~J. ví dụ: 6qRCq-7uộcE4 lẫeHn L-IS;G6PLbs-w-<5%BUa cú jp , hkc12IVt9wYC^Vt9jiYC^>6%^lwGD5co vệODzOBgDlweji Dz5tiatàm_,lUWQ4ngắt gắn6pCT 84bỏ5fJ%3H9o6 85GAe9K>Q.9 tải6jC_ l_bvQxQtii+j1BOf băm nội dungtiin6EnéRT 8.P5j#-5msao 6Si@FJ;k;kVc;k@ctắn6pxROjm gắnk76qqkqk1ZD1Z0I7pi4co vệ5tiatàm_,>Zt>f t>Zzã làmlc7>MSZt>MSWT7>f%T793pấ+SD93pấ+FcVDVFcV/:<mà FH.hyCINhO2h!Qhy h!Qh<Dh5g41kRWTTB;FO5YITy9 68F6.wYURF09 h3DF6.dD0UfỏiEvN2,RLED9ji D-/</-/</Rywk^/k70Oq767!XL7/7g1ọS^/Y9Ryjik7Zzã làms^58k^58Rq#S/7Z81kRqoZD76%Rq#SW7f%48<0e,eJmRPhơn.D64850gmật mvV.oG9iT.C4HlHt8@o :57w/XlmQR@;mảFl5%:hà2%ObD< bDaQ,m-m4lo~n7aQW Cargo.lockl=gS,ITM,ITxxNR69:u#lgx;xDaP8JPS@V gS@5I c2-d5<Jlx5i, d4G;Xtỗi,3uyksupport.g.app.tva,RNCnnl  - d== desktop (Z: d==yZl5%:hà2%Obật.PJpnhJrA7l.=uQgV:lMlhb(0G hbK)J; bạnT3ln ba/p4kèm tùy9XAJmPnh-.tgx2ng9s50_ l_bvQxQđang2Dv so sáEwSDebianvm6LtpP/tpPi_/eC8^T1inc#.S5S9sW!U7c SgiảAY8Bfq-ej:C#jMqj8pdtt vừay.; bạnXng ck sổX>#từ ~I,weNpNU quaC:BfqnCc.P5F0chỉaphGgisUYX loopbackkBtfHf~BtfHfi2~XCIPklỗiZènScặt9 h3cRgiUOJ%Zèncg=.thCQJMrnJ9.kX0Vk6iKi Z6u>ghi34Yk>c@>;I7ay7ế6hun.d>;N+1np và !HSQ>cóReC9.ZYS8H<ZQ=;Sduy nh-=-Z1cn=-/R=N1ac=n Z0=;Y=N<F4epkvzzIm15JD=-Klhbm15J~3-+B;N+1RH;FxohYdB4!6p8:0Ha-rlDX0: xlDX0: x (at:ua:H; lD: b)Zp<jtoopback2Mw:<l%2R<đz0;_:vJdiễn raO5.BF!ECA5a6xFnằm8.lD.
DcC;osx22xiGcXgqK hai gJ9P c4BKAjFsK1ieừFszSjQ:yw7w@^ r!>thi dvuc 8GY>d4an5y>T duy QxD>~@>4!id^V%>! lớn>>w0>>Z hkcLiYI>thi l%2X#zFbáo-86XUzXUwhkc9w1U1K10g1UDEzF_0y4F6#z^^O7u_:yu7u@^OX1Bu6z8cgVw0r^z8I1U-!+i ts0sơ1ồEgSKMKR#0gR;RDEzV gSUYUUa%82IyAtr_R0KvXKWnAsiêuvXUsiêuvAgtvazNCFP0thNt l7Vw0.JQ=MG;IbmôQnhaHAi.  - z= z (Z: z/cli=w:PQ00i lQnid0.ilnpxid0HThw8x-8Qt% daEmQMR t%dBMvKt !eGữe tốcaBTliN/a:u (0)liD3_zkMIkdkT+iusTmn(key id) BMIvoch hợpmn(key id) BTwBMR t%dwBTwgiscNH% 14hpphâeB cú jp aaphGRFC 8785jGối (0)liL+iusuN03%H)BnKn 06OlF8.P/u.hn m?Z lờJ0: h2+2nhBuGặ29mfh200gj#đbvị87U "K"-v dựW"b:_"gd=đbvị87U "K"-v dựW"b"g4#xgiá3ị#xgiá3ị_###w ttt1ốiwLba/.,<<: bỏ _,pE ds4 mặc5.TEtNpO:y7.Ar;~ltHRf~I.z9Xdz9Xd (at:u>; lD:H)9#y>edAG:pw lJ~B.I@bO8!.HNbAb8.lưu ýMlưu ý:e0#pXZa2gắn.%5v3Fdmà2ình, âm7aE9h=t1ộngQ.Y1ến khi bạn bDO5.@2a@2aco#OhaiHA2ggFy hệ1Bu hfD9A7:A4, yxl#A2Ui.ZIPM#LHPS;405K h=chUL#mPc3iứMựSRcv08 c3I!M.S4lập5K h=chaSDtửi5PING t7q.L/ tập p.LSFuYpE0;PHBQ~ZYp0;VHCZT1rwT1Cw~WI~Wvắ2mặt n~ daIn~SraKf/i^UndX r/uc3iứMựScZSc@FXZangSCn p0;VHCZ3i L+Y3i LiLAagqthCAYi_OmABV Bxeu,=;,.xeu,=;,Zumbc H%QđYjJT.C4HlHt8@o :57ji/B;Ifôi phA=;NbLnp và.!AA0iGh+ngD header LocationjQ96mPisc 9XfiGh+ngthayChHoZă2lp bhEd5>P+LXy.NUPiúpinhân AI;e=j/j!.thayChHoZă2lp bhEd5.NLXyzA 4Jj.NUPiúpinhân AI;e=j/X.0J vKt !H bytevm6LIIIp^6ndng3i sẽ d4g, hkc3lRBiY8onXINGIUSr?Z lờJCq4a 1n6UaQ4a 2;INa 2 H^ components.z.versionqn 1-33Jsz: ,Oe (1-3)34: ,Oe (1-4)34: TenA@hQC@J1>nđh.on.yj25AYd6 d^klt.Y8CvrS_GẩZoán b/R8kCt~/^hg.BdKFep (1W@ln5_)
C linux:

CZ:
iB+m; ^G vJg++zG3;PG6lxsaug+b3;_G9PC_aR^GzG3:Flưu5#JH6tQ<wn;^m6n!,Fd4Eroot.Q:7ao townINVn;.Q:n tạoWqgQ8 5u Apple SiliconOmA:g:
g 5uZos 153ở lvT7ựcWtT<,;ud=đjm Ucể kjm7ử bql_%ms t4n bộ Ltùy9XV áp dụnga^Jlinux4A6/.y%Yb/.4A6/.PUb/.s~Tk.if2.NfxEOSsai..nhóm LKiVvLi.=uxi2coEmà Fe~nX1.yif2yNfxEOSsaiy.nhóm LKiVvLiHThm nvp9@n:HJ2+~m1angO l%2K<N+M,b _Jmedạ2K<WM,b _Jm6J^pr!U<@=b;,KiA@F-zPOJB;e8hVn sàa#phOBuX.J2MKA gha.9V8<h!.đz8#IbmôQnh.I@bO8!<T>Hz~B.I4, nMKNb.9sCF 59sCd4kêER9choEW;yj25AWh2+ngsY mac ngsYZGh+2rSi kêEXT phPc3lut kê mA~I:H.Bq-eq drYHa. drab.q (K)lhb..qIJ=.AgKi.q1ờ1.,IKf;; vìLnhữMư vunISGdKB;Nr.,d+3M,d+3 (m7oát 0):I6:IcXI69.cW2:9.cD:4!ECQ7DsauXy7:A4, yxl#A2Ui.sauXPr;A hutHt.y%XjOvDxphút.5NL :UiO0,jpr!U, nvb3vpi mdJ2yB;p4khôi phAli56yBbdn ^dóJB.bdF!,hr vẫnP wiOK.AN_A7l.YrJ,,G3T66@ 3. MKZk3ocoqua ,,hWEứFgửci5vJở;.Yr_h@ 3. MKZk3ocoqua ,,hWEứFgửci5vJở;. nếu ,I ghGUi, sE ghGUi ,8 mà 31aa..F8Zươngp8H<8^J9, 0p8jC v7UgS, vOh-8O6..n daE>RI.405O>RnRrI.X~cmQR~W;mảF~cgWgcggW;VfAWWecdanhonheW/MQ/XWPI%1tvRWPRNCemuxP0  -W=W integration (Z:W=yZQ2tp1;/LLNR69:uWJc;-%1L2gL;LDaP1;aLD;a:aT~,yEo,0 ở c2i,7_%H.a d-quaqnh:hệ7H,Lfo SgMDcUWQ<Ua1YeFae4n<Ua1BFae4n<^8<N!E>h2<IOy1ủ<D!E>h<@11YOGWFe+@GWCFe+fiT7pi3+c khiVf+YfiIOy1ủm:uQE0-gdkm:uQE0n lKtdk dfớp;mqO_t =.rn@n.kX0@kđối sốFrõMCn 4rõMr4draMrC4draMx<úcas.Mx<úcYWMPkx1sc URLMnâng6=.URLVpho#nqépMURLVuserinfonqépMa ds.5O, rMliD bNnKCYHQ~IE:SPỡ.%sTQszw+j1ú2vK9.mghibb, nvpEAb8XJ8s6DEW: m4l#E hai Aa l~n.o4bao1ờEfN2li;-m7PT lovNngPpO7M8sgiờ1, ngay-M8FeựW: m4loAa l~n.-m7PT lo8fNngPpO7MB.4T6:ngay-OK#bI@n.J2Mb.r5 L!
SOLSTONE_PACK_vi
}
solstone_msg() {
    _sol_pack_id=$1
    case "$_sol_pack_id" in
        ""|*[!0-9]*)
            _sol_pack_resolve
            ;;
    esac
    case "$_sol_pack_id" in
        ""|*[!0-9]*)
            return
            ;;
    esac
    shift
    _sol_pack_want=${SOLSTONE_LANG:-en-US}
    case "$_sol_pack_want" in
        en-US|es-419|de|it|te|th|hi|my|zh-Hans|fr|pt-BR|id|ja|ko|mr|vi) ;;
        *) _sol_pack_want=en-US ;;
    esac
    if [ "${_sol_pack_loaded:-}" != "$_sol_pack_want" ]; then
        IFS= read -r _sol_pack_line <<'SOLSTONE_READ_CHECK'
é
SOLSTONE_READ_CHECK
        [ "$_sol_pack_line" = 'é' ] || _sol_pack_want=en-US
        case "$_sol_pack_want" in
        en-US) _sol_load_en_US ;;
        es-419) _sol_load_es_419 ;;
        de) _sol_load_de ;;
        it) _sol_load_it ;;
        te) _sol_load_te ;;
        th) _sol_load_th ;;
        hi) _sol_load_hi ;;
        my) _sol_load_my ;;
        zh-Hans) _sol_load_zh_Hans ;;
        fr) _sol_load_fr ;;
        pt-BR) _sol_load_pt_BR ;;
        id) _sol_load_id ;;
        ja) _sol_load_ja ;;
        ko) _sol_load_ko ;;
        mr) _sol_load_mr ;;
        vi) _sol_load_vi ;;
        esac
        _sol_pack_loaded=$_sol_pack_want
    fi
    _sol_pack_select
    _sol_pack_spell
    _sol_pack_tail=$_sol_pack_rec
    while :; do
        case "$_sol_pack_tail" in
            *"$_sol_pack_us"*)
                _sol_pack_piece=${_sol_pack_tail%%"$_sol_pack_us"*}
                _sol_pack_tail=${_sol_pack_tail#*"$_sol_pack_us"}
                _sol_pack_done=0
                ;;
            *)
                _sol_pack_piece=$_sol_pack_tail
                _sol_pack_done=1
                ;;
        esac
        case "$_sol_pack_piece" in
            "$_sol_pack_rs"*)
                _sol_pack_n=${_sol_pack_piece#"$_sol_pack_rs"}
                _sol_pack_k=0
                _sol_pack_val=
                for _sol_pack_arg in "$@"; do
                    _sol_pack_k=$((_sol_pack_k + 1))
                    if [ "$_sol_pack_k" -eq "$_sol_pack_n" ]; then
                        _sol_pack_val=$_sol_pack_arg
                        break
                    fi
                done
                printf '%s' "$_sol_pack_val"
                ;;
            *)
                printf '%s' "$_sol_pack_piece"
                ;;
        esac
        if [ "$_sol_pack_done" -eq 1 ]; then
            break
        fi
    done
}
# packed-reader-end

main() {
    if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_MATCH+x}" = x ]; then
        solstone_match_tag "$SOLSTONE_TEST_MATCH"
        exit 0
    fi
    solstone_prepare_lang "$@"
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_LANG_PROBE:-}" ]; then
        printf '%s\n' "tag=$SOLSTONE_HUMAN_LANG"
        if env | grep '^SOLSTONE_LANG=' >/dev/null 2>&1; then
            printf '%s\n' exported=yes
        else
            printf '%s\n' exported=no
        fi
        if env | grep '^SOLSTONE_INSTALL_LANG=' >/dev/null 2>&1; then
            printf '%s\n' child_install_lang=yes
        else
            printf '%s\n' child_install_lang=no
        fi
        printf '%s\n' "lc_all=${LC_ALL-}"
        printf '%s\n' "lang=${LANG-}"
        printf '%s\n' "lc_messages=${LC_MESSAGES-}"
        exit 0
    fi
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_SHOW:-}" ]; then
        if [ -n "$SOLSTONE_EXPLICIT_LANG" ]; then
            SOLSTONE_LANG=$(solstone_match_tag "$SOLSTONE_EXPLICIT_LANG")
        fi
        solstone_msg "$SOLSTONE_TEST_SHOW" "$@"
        exit 0
    fi
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_CONSENT:-}" ]; then
        if package_reply_is_yes "$SOLSTONE_TEST_CONSENT"; then
            printf '%s\n' yes
            exit 0
        fi
        printf '%s\n' no
        exit 1
    fi
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_TEST_GRAMMAR:-}" ]; then
        refuse_missing_prerequisite "$1" "$SOLSTONE_TEST_GRAMMAR" "$2" "$3" "$4"
    fi
    parse_args "$@"
    JOURNAL_PREFIX="$OPT_PREFIX"
    detect_host
    if [ "$HOST_OS" = "darwin" ]; then
        run_macos
    fi
    validate_requested_coordinates
    preflight_linux_prerequisites

    SCRATCH_DIR=$(mktemp -d /var/tmp/solstone-install.XXXXXX 2>/dev/null || mktemp -d /tmp/solstone-install.XXXXXX)
    chmod 0700 "$SCRATCH_DIR"
    trap cleanup_scratch 0
    trap 'TREE_TXN_ACTIVE=0; report_exit refusal interrupted "$(interrupted_message)"' HUP INT TERM
    init_awk_parser

    case "$OPT_ROUTE" in
        tree|package)
            if [ -f /etc/debian_version ] || command -v dpkg >/dev/null 2>&1; then
                PKG_VARIANT="deb"
            else
                PKG_VARIANT="rpm"
            fi
            ;;
        deb)
            PKG_VARIANT="deb"
            ;;
        rpm)
            PKG_VARIANT="rpm"
            ;;
        *)
            report_exit "refusal" "unknown-argument" "$(solstone_msg 470 "$OPT_ROUTE")"
            ;;
    esac
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] && [ "$OPT_ROUTE" != tree ] && ! package_tools_faked; then
        for package_tool in $(package_route_tools); do
            command -v "$package_tool" >/dev/null 2>&1 \
                || report_exit refusal missing-package-tool "$(solstone_msg 282 "--route" "$OPT_ROUTE" "$package_tool" "--route")"
        done
    fi

    init_pq_mode

    if [ "$PQ_ACTIVE" -eq 1 ]; then
        if MINISIGN=$(command -v minisign 2>/dev/null) && [ -x "$MINISIGN" ]; then
            MINISIGN_MODE="cli"
        else
            MINISIGN=""
            MINISIGN_MODE="builtin"
        fi
    else
        MINISIGN_MODE="cli"
        select_minisign "$HOST_ARCH" "$SCRATCH_DIR" online \
            || report_exit refusal verifier-missing "$(solstone_msg 51 "minisign" "$(install_hint minisign "$(os_release_path)")")"
    fi

    if [ -z "$OPT_VERSION" ]; then
        latest_file="${SCRATCH_DIR}/latest"
        fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/latest" "$latest_file" "$CATALOGUE_LATEST_MAX_BYTES" "latest"
        validate_latest_file "$latest_file"
    else
        RESOLVED_VERSION="$OPT_VERSION"
    fi

    manifest_file="${SCRATCH_DIR}/platform.json"
    manifest_sig="${SCRATCH_DIR}/platform.json.minisig"

    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json" "$manifest_file" 4194304 "$(solstone_msg 325)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json" "$manifest_file" "$RESOLVED_VERSION"
    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json.minisig" "$manifest_sig" 16384 "$(solstone_msg 326)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json.minisig" "$manifest_sig"

    verify_minisign_signature "$manifest_file" "$manifest_sig" "$PLATFORM_PUBKEY"

    manifest_dir="${SCRATCH_DIR}/manifest"
    mkdir -p "$manifest_dir"

    awk_stderr="${SCRATCH_DIR}/awk.err"
    if ! awk -v schema_mode=platform -v out_dir="$manifest_dir" -f "${SCRATCH_DIR}/parse_manifest.awk" "$manifest_file" 2>"$awk_stderr"; then
        awk_err_msg=$(head -n 1 "$awk_stderr" | tr -d '\r\n')
        case "$awk_err_msg" in
            *duplicate-key*)
                report_exit "refusal" "duplicate-key" "$(solstone_msg 262 "$awk_err_msg")"
                ;;
            *)
                report_exit "refusal" "schema-invalid" "$(solstone_msg 272 "$awk_err_msg")"
                ;;
        esac
    fi

    validate_manifest_identity

    catalogue_has_tmux=0
    [ ! -d "${manifest_dir}/components/tmux" ] || catalogue_has_tmux=1
    resolve_journal_prefix

    if [ "$OPT_LIST" -eq 1 ]; then
        if [ "$OPT_JSON" -eq 1 ]; then
            if [ "$catalogue_has_tmux" -eq 1 ]; then
                printf '{"status":"success","root_code":"list","message":"Catalogue retrieved","lane":"%s","platform_version":"%s","arch":"%s","route":"%s","lock_state":"unlocked","snapshot_consistency":"unlocked","receipt_paths":[],"notices":[],"verification_layers":"%s","components":{"journal":{"version":"%s"},"desktop":{"version":"%s"},"tmux":{"version":"%s"}}}\n' \
                    "$OPT_LANE" "$RESOLVED_VERSION" "$HOST_ARCH" "$OPT_ROUTE" \
                    "$(current_verification_layers)" \
                    "$(cat "${manifest_dir}/components/journal/version" 2>/dev/null || echo "")" \
                    "$(cat "${manifest_dir}/components/desktop/version" 2>/dev/null || echo "")" \
                    "$(cat "${manifest_dir}/components/tmux/version" 2>/dev/null || echo "")"
            else
                printf '{"status":"success","root_code":"list","message":"Catalogue retrieved","lane":"%s","platform_version":"%s","arch":"%s","route":"%s","lock_state":"unlocked","snapshot_consistency":"unlocked","receipt_paths":[],"notices":[],"verification_layers":"%s","components":{"journal":{"version":"%s"},"desktop":{"version":"%s"}}}\n' \
                    "$OPT_LANE" "$RESOLVED_VERSION" "$HOST_ARCH" "$OPT_ROUTE" \
                    "$(current_verification_layers)" \
                    "$(cat "${manifest_dir}/components/journal/version" 2>/dev/null || echo "")" \
                    "$(cat "${manifest_dir}/components/desktop/version" 2>/dev/null || echo "")"
            fi
        else
            _sol_list_saved=$SOLSTONE_LANG
            SOLSTONE_LANG=en-US
            if [ -t 1 ] && [ "$OPT_NON_INTERACTIVE" -eq 0 ] && solstone_utf8_usable; then
                SOLSTONE_LANG=$(solstone_human_tag)
            fi
            solstone_msg 368
            solstone_msg 251 "$(cat "${manifest_dir}/components/journal/version" 2>/dev/null || echo "")"
            solstone_msg 139 "$(cat "${manifest_dir}/components/desktop/version" 2>/dev/null || echo "")"
            if [ "$catalogue_has_tmux" -eq 1 ]; then
                solstone_msg 438 "$(cat "${manifest_dir}/components/tmux/version" 2>/dev/null || echo "")"
            fi
            SOLSTONE_LANG=$_sol_list_saved
        fi
        cleanup_scratch
        exit 0
    fi

    if [ -z "$OPT_COMPONENTS" ] && [ "$OPT_UPGRADE" -eq 1 ]; then
        discover_upgrade_selection
    elif [ -z "$OPT_COMPONENTS" ]; then
        interactive_selection_menu
    fi

    if [ -z "$SELECTED_COMPONENTS" ]; then
    case "$OPT_COMPONENTS" in
        all|capture)
            bundle_base=journal
            [ "$OPT_COMPONENTS" = all ] || bundle_base=cli
            bundle_desktop=1
            [ -d "${manifest_dir}/components/desktop/arches/${HOST_ARCH}" ] || bundle_desktop=0
            bundle_tmux=1
            if [ "$catalogue_has_tmux" -eq 0 ]; then
                bundle_tmux=0
            elif [ "$OPT_NO_START" -eq 0 ] && ! tmux_available; then
                bundle_tmux=0
            fi
            SELECTED_COMPONENTS="$bundle_base"
            [ "$bundle_desktop" -eq 0 ] || SELECTED_COMPONENTS="$SELECTED_COMPONENTS desktop"
            [ "$bundle_tmux" -eq 0 ] || SELECTED_COMPONENTS="$SELECTED_COMPONENTS tmux"
            notice_msg=""
            if [ "$catalogue_has_tmux" -eq 1 ]; then
                if [ "$bundle_desktop" -eq 0 ] && [ "$bundle_tmux" -eq 0 ]; then
                    notice_msg="the desktop app isn't available for $HOST_ARCH and tmux is not installed; installing $bundle_base."
                elif [ "$bundle_desktop" -eq 0 ]; then
                    notice_msg="the desktop app isn't available for $HOST_ARCH; installing $bundle_base and tmux."
                elif [ "$bundle_tmux" -eq 0 ]; then
                    notice_msg="tmux is not installed; installing $bundle_base and desktop. to add solstone for tmux later, install tmux and run: curl -fsSL https://solstone.app/install.sh | sh -s -- --components tmux"
                fi
            else
                if [ "$bundle_desktop" -eq 0 ]; then
                    notice_msg="the desktop app isn't available for $HOST_ARCH; installing $bundle_base."
                fi
            fi
            if [ -n "$notice_msg" ]; then
                log_info "$(solstone_msg 290 "$notice_msg")"
                OPT_NOTICES_JSON="[\"$notice_msg\"]"
            fi
            ;;
        *)
            raw_comps=$(echo "$OPT_COMPONENTS" | tr ',' ' ')
            has_journal=0
            has_cli=0
            for c in $raw_comps; do
                case "$c" in
                    journal) has_journal=1 ;;
                    cli) has_cli=1 ;;
                    desktop)
                        if [ ! -d "${manifest_dir}/components/desktop/arches/${HOST_ARCH}" ]; then
                            report_exit "refusal" "desktop-aarch64" "$(solstone_msg 376 "$HOST_ARCH")"
                        fi
                        ;;
                    tmux)
                        if [ "$catalogue_has_tmux" -eq 0 ] && [ "$OPT_UPGRADE" -eq 0 ] && [ "$OPT_UNINSTALL" -eq 0 ]; then
                            report_exit "refusal" "invalid-selection" "$(solstone_msg 371)"
                        fi
                        ;;
                    *)
                        report_exit "refusal" "unknown-component" "$(solstone_msg 471 "$c")"
                        ;;
                esac
            done
            if [ $has_journal -eq 1 ] && [ $has_cli -eq 1 ]; then
                report_exit "refusal" "source-ambiguous" "$(solstone_msg 32)"
            fi
            SELECTED_COMPONENTS=""
            for c in $raw_comps; do
                case " $SELECTED_COMPONENTS " in
                    *" $c "*) ;;
                    *) SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }$c" ;;
                esac
            done
            [ -n "$SELECTED_COMPONENTS" ] || report_exit refusal missing-value "$(solstone_msg 279 "--components")"
            ;;
    esac
    fi

    case " $SELECTED_COMPONENTS " in
        *" journal "*|*" cli "*)
            if standalone_receipt_present && ! tree_receipt_records_journal; then
                if [ "$OPT_UNINSTALL" -eq 1 ]; then
                    report_exit refusal standalone-install "$(solstone_msg 390 "$STANDALONE_PREFIX" "--upgrade")"
                fi
                sel_role=journal
                case " $SELECTED_COMPONENTS " in *" cli "*) sel_role=cli ;; esac
                detect_standalone_journal "$sel_role"
            elif standalone_receipt_present && [ "${JOURNAL_PREFIX:-$OPT_PREFIX}" != "$STANDALONE_PREFIX" ] && [ "$OPT_PREFIX" != "$STANDALONE_PREFIX" ]; then
                report_exit refusal standalone-install "$(solstone_msg 416 "$STANDALONE_PREFIX" "https://github.com/solpbc/solstone/blob/main/INSTALL.md")"
            fi
            ;;
    esac

    requested_components="$SELECTED_COMPONENTS"
    REPORT_COMPONENTS="$requested_components"
    TREE_SELECTED_COMPONENTS=""
    PACKAGE_SELECTED_COMPONENTS=""
    for comp in $requested_components; do
        require_existing=0
        if [ "$OPT_UPGRADE" -eq 1 ] || [ "$OPT_UNINSTALL" -eq 1 ]; then require_existing=1; fi
        if ! resolve_component_route "$comp" "$require_existing"; then
            if [ "$OPT_UNINSTALL" -eq 1 ]; then
                UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${comp}"
            else
                report_exit "refusal" "not-installed" "$(solstone_msg 37 "$comp")"
            fi
        fi
    done
    if [ -n "$TREE_SELECTED_COMPONENTS" ] && [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        OPT_ROUTE="mixed"
    elif [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        OPT_ROUTE="$PKG_VARIANT"
    else
        OPT_ROUTE="tree"
    fi

    if [ -n "$PQ_DESKTOP_PENDING" ]; then
        case " $TREE_SELECTED_COMPONENTS " in
            *" $PQ_DESKTOP_PENDING "*) ;;
            *) desktop_verifier_missing ;;
        esac
    fi

    for comp in $SELECTED_COMPONENTS; do
        if [ "$comp" = "cli" ]; then
            c_key="journal"
        else
            c_key="$comp"
        fi
        if [ "$c_key" = "tmux" ] && [ "$catalogue_has_tmux" -eq 0 ]; then
            continue
        fi
        check_var="tree"
        case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) check_var="$PKG_VARIANT" ;; esac
        if [ ! -d "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${check_var}" ]; then
            report_exit "refusal" "incomplete-variants" "$(solstone_msg 481 "${check_var}" "${comp}" "${HOST_ARCH}")"
        fi
    done

    for comp in $SELECTED_COMPONENTS; do
        case "$comp" in
            journal|cli)
                c_key="journal"
                expected_key_id="$JOURNAL_KEY_ID"
                ;;
            desktop)
                c_key="desktop"
                expected_key_id="$DESKTOP_KEY_ID"
                ;;
            tmux)
                if [ "$catalogue_has_tmux" -eq 0 ]; then
                    continue
                fi
                c_key="tmux"
                expected_key_id="$TMUX_KEY_ID"
                ;;
            *)
                c_key="$comp"
                expected_key_id=""
                ;;
        esac

        check_var="tree"
        case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) check_var="$PKG_VARIANT" ;; esac

        actual_verifier_id=$(cat "${manifest_dir}/components/${c_key}/arches/${HOST_ARCH}/${check_var}/authority/verifier_id" 2>/dev/null || echo "")
        expected_verifier_id="minisign:${expected_key_id}"
        if [ "$actual_verifier_id" != "$expected_verifier_id" ]; then
            report_exit "refusal" "pin-mismatch" "$(solstone_msg 278 "verifier_id" "$actual_verifier_id" "$expected_verifier_id" "$comp")"
        fi
    done

    for comp in $SELECTED_COMPONENTS; do
        case "$comp" in
            journal|cli)
                check_var="tree"
                case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) check_var="$PKG_VARIANT" ;; esac
                preflight_journal_authority
                break
                ;;
        esac
    done

    for comp in $SELECTED_COMPONENTS; do
        case "$comp" in
            desktop)
                check_var="tree"
                case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) check_var="$PKG_VARIANT" ;; esac
                preflight_desktop_authority
                DESKTOP_PREFLIGHT_DONE=1
                break
                ;;
        esac
    done

    for comp in $SELECTED_COMPONENTS; do
        case "$comp" in
            tmux)
                if [ "$catalogue_has_tmux" -eq 0 ]; then
                    break
                fi
                check_var="tree"
                case " $PACKAGE_SELECTED_COMPONENTS " in *" $comp "*) check_var="$PKG_VARIANT" ;; esac
                preflight_tmux_authority
                break
                ;;
        esac
    done

    VERIFICATION_LAYERS=$(current_verification_layers)

    preflight_journal_downgrade

    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        report_exit "success" "dry-run-completed" "$(solstone_msg 328)"
    fi

    handle_tmux_move

    if [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        if [ "$TEST_SEAM" -eq 0 ]; then
            for package_tool in $(package_route_tools); do
                command -v "$package_tool" >/dev/null 2>&1 || report_exit refusal missing-package-tool "$(solstone_msg 321 "$package_tool")"
            done
            if [ "$(id -u)" -eq 0 ]; then
                for root_pkg_c in $PACKAGE_SELECTED_COMPONENTS; do
                    case "$root_pkg_c" in
                        journal|desktop|tmux)
                            [ "$(component_no_start "$root_pkg_c")" -eq 1 ] \
                                || report_exit refusal user-session-required "$(solstone_msg 341 "--no-start")"
                            ;;
                    esac
                done
            fi
        fi
    fi
    init_bundled_runtime
    [ -z "$PACKAGE_SELECTED_COMPONENTS" ] || init_package_helper
    acquire_installer_locks
    if [ -n "$PQ_RECOVERED" ]; then
        desktop_recovery_context || desktop_recovery_missing
        [ "$PQ_RECOVERY_DIGEST" = "$(digest_file "$PQ_RECOVERY_FILE")" ] || desktop_recovery_missing
    fi
    if [ -n "$PQ_DESKTOP" ]; then
        if [ -n "$PACKAGE_SELECTED_COMPONENTS" ] || [ "$PQ_DESKTOP" != "$(installed_desktop_verifier)" ]; then
            desktop_verifier_missing
        fi
    fi
    preflight_journal_downgrade
    prepare_desktop_updates
    if [ "$OPT_UNINSTALL" -eq 1 ]; then
        run_uninstall
    fi

    case " $TREE_SELECTED_COMPONENTS " in
        *" journal "*)
            if [ "$STANDALONE_MOVE" -eq 0 ] \
                && [ "$(receipt_value "$(tree_receipt_path)" component:journal status 2>/dev/null || true)" != installed ]; then
                AUTO_UPDATE_FRESH=1
            fi
            ;;
    esac

    if [ "$PQ_ACTIVE" -eq 1 ]; then
        [ -z "$TREE_SELECTED_COMPONENTS" ] || preverify_pq_tree_components "$TREE_SELECTED_COMPONENTS"
        [ -z "$PACKAGE_SELECTED_COMPONENTS" ] || preverify_pq_package_components "$PACKAGE_SELECTED_COMPONENTS"
    fi
    SELECTED_COMPONENTS="$TREE_SELECTED_COMPONENTS"
    if [ -n "$SELECTED_COMPONENTS" ]; then
        run_tree_install
    fi
    SELECTED_COMPONENTS="$PACKAGE_SELECTED_COMPONENTS"
    if [ -n "$SELECTED_COMPONENTS" ]; then
        run_package_install
    fi
    if [ -n "$TREE_SELECTED_COMPONENTS" ] && [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        finalize_tree_receipt_complete
    fi
    if [ -n "$PACKAGE_SELECTED_COMPONENTS" ] && [ -z "$TREE_SELECTED_COMPONENTS" ]; then
        align_tree_receipt_with_package
    fi
    SELECTED_COMPONENTS="$requested_components"

    tmux_move_finish
    PACKAGE_MORE_PENDING=0
    finalize_package_receipt_complete
    settle_empty_package_receipt
    for comp in desktop tmux; do
        case " $SUCCEEDED_COMPONENTS " in *" $comp "*) ;; *) continue ;; esac
        case " $UNCHANGED_COMPONENTS " in *" $comp "*) continue ;; esac
        prune_app_versions "$comp"
    done
    if [ -n "$PQ_RECOVERED" ]; then
        rm -f "$PQ_RECOVERY_FILE" || desktop_recovery_missing
    fi
    enable_automatic_updates

    report_exit "success" "${MOVE_ROOT_CODE:-installed}" "${MOVE_ROOT_MESSAGE:-$(solstone_msg 20)}"
}

main "$@"
}
