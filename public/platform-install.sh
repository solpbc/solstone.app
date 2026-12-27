#!/bin/sh
{
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc


INSTALLER_REVISION=35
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

cleanup_scratch() {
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
        printf '%s' "$(solstone_msg 174)"
    else
        printf '%s' "$(solstone_msg 173)"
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
                log_info "$(solstone_msg 154 "$fj_cmd" "open /init")"
            else
                log_info "$(solstone_msg 152 "$fj_cmd" "open /init")"
                log_info "$(solstone_msg 371)"
            fi
            log_info "$(solstone_msg 18 "$fj_cmd" "open /app/network/")"
        else
            log_info "$(solstone_msg 152 "$fj_cmd" "open /init")"
            if [ -n "$fj_port" ]; then
                log_info "$(solstone_msg 155 "SSH")"
                log_info "  ssh -N -L ${fj_port}:127.0.0.1:${fj_port} -L 7659:127.0.0.1:7659 YOUR_LOGIN@JOURNAL_COMPUTER"
                log_info "$(solstone_msg 331 "YOUR_LOGIN" "JOURNAL_COMPUTER" "SSH")"
                log_info "$(solstone_msg 411 "$fj_cmd" "open /init --print-url")"
            fi
            log_info "$(solstone_msg 19 "$fj_cmd" "open /app/network/ --print-url")"
        fi
    else
        if [ -z "$fj_port" ]; then
            log_info "$(solstone_msg 445 "/init" "http://localhost:5015/init")"
            return 0
        fi
        log_info "$(solstone_msg 153 "$fj_url" "/init")"
        if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
            if ! xdg-open "$fj_url/init" </dev/null >/dev/null 2>&1; then
                log_info "$(solstone_msg 370)"
            fi
        else
            log_info "$(solstone_msg 155 "SSH")"
            log_info "  ssh -N -L ${fj_port}:127.0.0.1:${fj_port} -L 7659:127.0.0.1:7659 YOUR_LOGIN@JOURNAL_COMPUTER"
            log_info "$(solstone_msg 332 "YOUR_LOGIN" "JOURNAL_COMPUTER" "SSH" "$fj_url" "/init")"
        fi
        log_info "$(solstone_msg 17 "$fj_url" "/app/network/")"
    fi
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
        *" desktop "*)
            [ "${HEADLESS_FRESH_MOVE:-0}" -eq 1 ] || log_info "$(solstone_msg 293)"
            ;;
        *)
            if [ "${HEADLESS_FRESH_MOVE:-0}" -eq 0 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && [ -d "${SCRATCH_DIR}/manifest/components/desktop/arches/${HOST_ARCH}" ]; then
                log_info "$(solstone_msg 444)"
                log_info "  curl -fsSL https://solstone.app/install.sh | sh -s -- --components desktop"
                log_info "$(solstone_msg 410)"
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
        rm -rf -- "$pav_dir" 2>/dev/null || true
    done
    IFS=$pav_oldifs
}

enable_automatic_updates() {
    [ "$HOST_OS" = linux ] && [ "$AUTO_UPDATE_FRESH" -eq 1 ] && [ "$OPT_NO_AUTO_UPDATE" -eq 0 ] \
        && [ "$(component_no_start journal)" -eq 0 ] && [ "$OPT_UPGRADE" -eq 0 ] || return 0
    case " $SUCCEEDED_COMPONENTS " in *" journal "*) ;; *) return 0 ;; esac
    eau_bin="${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin/solstone"
    "$eau_bin" update --automatic on </dev/null >/dev/null 2>&1 || return 0
    eau_off="solstone update --automatic off"
    [ "$OPT_NO_PATH" -eq 0 ] || eau_off="$(shell_quote "$eau_bin") update --automatic off"
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
        *" desktop "*)
            add_notice "$(solstone_msg 483 "$eau_off")"
            ;;
        *)
            add_notice "$(solstone_msg 485 "$eau_off")"
            ;;
    esac
}

point_package_route_at_repository() {
    [ "$HOST_OS" = linux ] && [ -n "$PACKAGE_SELECTED_COMPONENTS" ] || return 0
    ppr_etc=/etc
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_ETC_ROOT:-}" ]; then ppr_etc="$SOLSTONE_ETC_ROOT"; fi
    grep -rqsF 'updates.solstone.app/linux/' "$ppr_etc/apt/sources.list" "$ppr_etc/apt/sources.list.d" \
        "$ppr_etc/yum.repos.d" "$ppr_etc/zypp/repos.d" && return 0
    log_info "$(solstone_msg 446 "solstone.app/install#linux-packages")"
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
    log_info "$(solstone_msg 280)"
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
            message="$(solstone_msg 328 "$message")"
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
            message="$(solstone_msg 413 "$message" "$mr_receipt")"
        elif [ "$NATIVE_COMMITTED" -eq 1 ]; then
            message="$(solstone_msg 486 "$message" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "install.sh")"
        else
            mr_lead="$(solstone_msg 289)"
            [ "$code" != interrupted ] || mr_lead="$(solstone_msg 335)"
            message="$(solstone_msg 415 "$message" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "$mr_lead" "install.sh")"
        fi
        NATIVE_ATTEMPTED=0
    fi
    if [ "$status" != success ] && [ "$NATIVE_ATTEMPTED" -eq 1 ]; then
        rx_then="$(solstone_msg 290)"
        [ "$code" != interrupted ] || rx_then="$(solstone_msg 336)"
        if [ "$NATIVE_COMMITTED" -eq 1 ]; then
            message="$(solstone_msg 387 "$message" "install.sh")"
        elif ! journal_tree_shape_present; then
            message="$(solstone_msg 390 "$message" "$rx_then" "install.sh")"
        else
            if [ "$code" = interrupted ]; then rx_lead="$(solstone_msg 335)"; else rx_lead="$(solstone_msg 289)"; fi
            message="$(solstone_msg 285 "$message" "$rx_lead" "install.sh")"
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
            log_info "$(solstone_msg 323)"
        elif [ "$status" = "success" ]; then
            case "$operation" in
                upgrade) log_info "$(solstone_msg 473)" ;;
                uninstall) log_info "$(solstone_msg 462)" ;;
                *) log_info "$(solstone_msg 164)" ;;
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
                case "$OPT_ROUTE" in tree|mixed) log_info "$(solstone_msg 165 "$OPT_PREFIX")" ;; esac
                if [ "$OPT_NO_START" -eq 1 ]; then
                    log_info "$(solstone_msg 351 "--no-start")"
                elif [ -n "$OPT_NO_START_COMPONENTS" ]; then
                    log_info "$(solstone_msg 351 "--no-start-components $OPT_NO_START_COMPONENTS")"
                fi
                if [ "$OPT_NO_PATH" -eq 0 ] && [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env" ]; then
                    env_command=". \"${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env\""
                    log_info "$(solstone_msg 476 "$env_command")"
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
        *) report_exit "refusal" "unsupported-platform" "$(solstone_msg 292 "$u_os")" ;;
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
        report_exit "refusal" "unsupported-arch" "$(solstone_msg 363)"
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
        neither) rmp_found="$(solstone_msg 479)" ;;
        *) rmp_found="$(solstone_msg 480)" ;;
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
        _sol_neither="$(solstone_msg 279)"
        refuse_missing_prerequisite "missing-fetch-tool" neither "$(solstone_msg 284 "$_sol_neither" "curl" "wget")" curl "$(solstone_msg 291)"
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
            awk) plp_package=gawk; plp_purpose="$(solstone_msg 198)" ;;
            sha256sum) plp_package=coreutils; plp_purpose="$(solstone_msg 198)" ;;
            *) plp_package="$plp_tool"; plp_purpose="$(solstone_msg 199)" ;;
        esac
        refuse_missing_prerequisite "missing-tool" one "$plp_tool" "$plp_package" "$plp_purpose"
    done
    if [ "$OPT_DRY_RUN" -eq 0 ] && [ "$OPT_LIST" -eq 0 ] && ! command -v flock >/dev/null 2>&1; then
        refuse_missing_prerequisite "lock-tool-missing" one flock util-linux "$(solstone_msg 197)"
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
        || macos_refuse unsupported-platform "$(solstone_msg 253)"
    mac_major=${mac_version%%.*}
    case "$mac_major" in ""|*[!0-9]*) macos_refuse unsupported-platform "$(solstone_msg 254 "$mac_version")" ;; esac
    [ "$mac_major" -ge 15 ] \
        || macos_refuse unsupported-platform "$(solstone_msg 365)"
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
        *) macos_refuse unknown-component "$(solstone_msg 468 "$1")" ;;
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
        macos_refuse app-invalid "$(solstone_msg 148 "$mva_path")"
    fi
    if [ "$mva_context" = installed ]; then
        "$MACOS_CODESIGN" --verify --deep --verbose=2 "$mva_path" >/dev/null 2>&1 \
            || macos_refuse signature-invalid "$(solstone_msg 379 "$MAC_COMPONENT_NAME")"
    else
        "$MACOS_CODESIGN" --verify --strict --deep --verbose=2 "$mva_path" >/dev/null 2>&1 \
            || macos_refuse signature-invalid "$(solstone_msg 373 "$MAC_COMPONENT_NAME")"
    fi
    mva_details="${SCRATCH_DIR}/codesign-details.$$"
    "$MACOS_CODESIGN" -dvvv "$mva_path" >"$mva_details" 2>&1 \
        || macos_refuse_app signature-invalid \
            "$(solstone_msg 376 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 382 "$MAC_COMPONENT_NAME")"
    grep -Fqx "Identifier=$mva_id" "$mva_details" \
        || macos_refuse_app identity-mismatch \
            "$(solstone_msg 374 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 380 "$MAC_COMPONENT_NAME")"
    grep -Fqx "TeamIdentifier=$MAC_COMPONENT_TEAM" "$mva_details" \
        || macos_refuse_app identity-mismatch \
            "$(solstone_msg 375 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 381 "$MAC_COMPONENT_NAME")"
    "$MACOS_SPCTL" --assess --type execute --verbose=2 "$mva_path" >/dev/null 2>&1 \
        || macos_refuse_app notarization-invalid \
            "$(solstone_msg 250 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 252 "$MAC_COMPONENT_NAME")"
}

macos_fetch_dmg() {
    mfd_route="$1"
    mfd_channel="$2"
    mfd_dest="$3"
    mfd_url="${MACOS_DOWNLOAD_ORIGIN}/download/${mfd_route}/latest"
    mfd_headers="${SCRATCH_DIR}/macos-headers.$$"
    log_info "$(solstone_msg 142 "$MAC_COMPONENT_NAME")"
    command -v curl >/dev/null 2>&1 \
        || macos_refuse missing-fetch-tool "$(solstone_msg 118 "curl")"
    detect_curl_retry_all_errors
    mfd_code=$(curl -q -s -S --connect-timeout 10 --max-time 120 --retry 0 --max-redirs 0 \
        -w "%{http_code}" -D "$mfd_headers" -o /dev/null "$mfd_url") || mfd_code="000"
    if [ "$mfd_code" = "000" ]; then
        macos_refuse fetch-failed "$(solstone_msg 52 "$mfd_url")"
    elif [ "$mfd_code" != "302" ]; then
        macos_refuse fetch-failed "$(solstone_msg 159 "HTTP" "$mfd_code" "$mfd_url")"
    fi
    mfd_location=$(grep -i '^Location:' "$mfd_headers" | head -n 1 | awk '{print $2}' | tr -d '\r\n')
    if [ "$TEST_SEAM" -eq 1 ]; then
        case "$mfd_location" in
            "${MACOS_DOWNLOAD_ORIGIN}/${mfd_channel}/"*.dmg) ;;
            *) macos_refuse redirect-refused "$(solstone_msg 395)" ;;
        esac
    else
        case "$mfd_location" in
            "https://updates.solstone.app/${mfd_channel}/"*.dmg) ;;
            *) macos_refuse redirect-refused "$(solstone_msg 395)" ;;
        esac
    fi
    case "$mfd_location" in *'?'*|*'#'*|*'@'*) macos_refuse redirect-refused "$(solstone_msg 394)" ;; esac
    mfd_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 1 $CURL_RETRY_ALL_ERRORS --max-redirs 0 \
        -w "%{http_code}" -o "$mfd_dest" "$mfd_location") || mfd_code="000"
    if [ "$mfd_code" = "000" ]; then
        macos_refuse fetch-failed "$(solstone_msg 141 "$MAC_COMPONENT_NAME")"
    elif [ "$mfd_code" != "200" ]; then
        macos_refuse fetch-failed "$(solstone_msg 160 "HTTP" "$mfd_code" "$MAC_COMPONENT_NAME")"
    fi
    enforce_file_limit "$mfd_dest" 1073741824 "$(solstone_msg 138 "$MAC_COMPONENT_NAME")"
}

macos_install_component() {
    mic_component="$1"
    macos_component_identity "$mic_component"
    mic_destination="${MACOS_APPLICATIONS}/${MAC_COMPONENT_NAME}"

    if [ -e "$mic_destination" ] || [ -L "$mic_destination" ]; then
        macos_verify_app "$mic_destination" "$MAC_COMPONENT_ID" installed
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${mic_component}"
        log_info "$(solstone_msg 193 "$MAC_COMPONENT_NAME")"
        if [ "$OPT_DRY_RUN" -eq 0 ]; then
            return 0
        fi
    fi

    if [ ! -d "$MACOS_APPLICATIONS" ] || [ -L "$MACOS_APPLICATIONS" ]; then
        macos_refuse applications-unavailable "$(solstone_msg 194 "$MACOS_APPLICATIONS")"
    fi
    if [ "$OPT_DRY_RUN" -eq 0 ] && [ ! -w "$MACOS_APPLICATIONS" ]; then
        macos_refuse applications-unwritable "$(solstone_msg 196 "$MACOS_APPLICATIONS" "Finder")"
    fi

    mic_dmg="${SCRATCH_DIR}/${mic_component}.dmg"
    macos_fetch_dmg "$MAC_COMPONENT_ROUTE" "$MAC_COMPONENT_CHANNEL" "$mic_dmg"
    "$MACOS_CODESIGN" --verify --strict --verbose=2 "$mic_dmg" >/dev/null 2>&1 \
        || macos_refuse signature-invalid "$(solstone_msg 377 "$MAC_COMPONENT_NAME")"
    "$MACOS_SPCTL" --assess --type open --context context:primary-signature --verbose=2 "$mic_dmg" >/dev/null 2>&1 \
        || macos_refuse notarization-invalid "$(solstone_msg 251 "$MAC_COMPONENT_NAME")"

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
        macos_refuse install-conflict "$(solstone_msg 481 "$MAC_COMPONENT_NAME")"
    fi
    rmdir "$mic_stage_root" 2>/dev/null || true
    MACOS_STAGE_ROOT=""
    if ! "$MACOS_HDIUTIL" detach "$mic_mount" -quiet >/dev/null 2>&1; then
        log_info "$(solstone_msg 287 "$MAC_COMPONENT_NAME")"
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
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 354 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 3 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 4 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 7 > /dev/tty)
    mac_tries=0
    while :; do
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 343 "Enter" > /dev/tty)
        read -r mac_choice < /dev/tty \
            || macos_refuse invalid-selection "$(solstone_msg 281)"
        case "$mac_choice" in
            1) OPT_COMPONENTS="all"; return 0 ;;
            ""|2) OPT_COMPONENTS="journal"; return 0 ;;
            3) OPT_COMPONENTS="app"; return 0 ;;
        esac
        mac_tries=$((mac_tries + 1))
        [ "$mac_tries" -lt 3 ] || macos_refuse invalid-selection "$(solstone_msg 187 "$mac_choice")"
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 195 "$mac_choice" > /dev/tty)
    done
}

run_macos() {
    macos_select_tools
    [ -n "${HOME:-}" ] \
        || macos_refuse home-unavailable "$(solstone_msg 10)"
    macos_check_version
    if [ "$OPT_LANE" != release ] || [ -n "$OPT_VERSION" ]; then
        macos_refuse unsupported-option "$(solstone_msg 392)"
    fi
    if [ "$OPT_UPGRADE" -eq 1 ]; then
        macos_refuse app-updates-in-app "$(solstone_msg 393)"
    fi
    if [ "$OPT_UNINSTALL" -eq 1 ]; then
        macos_refuse unsupported-option "$(solstone_msg 391)"
    fi
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] || [ "$OPT_PREFIX_EXPLICIT" -eq 1 ] || [ "$OPT_ORIGIN_EXPLICIT" -eq 1 ] \
        || [ "$OPT_NO_START" -eq 1 ] || [ "$OPT_NO_PATH" -eq 1 ] || [ "$OPT_NO_AUTO_UPDATE" -eq 1 ] \
        || [ "$OPT_CONFIRM_PACKAGE_COMMAND" -eq 1 ] || [ -n "$OPT_NO_START_COMPONENTS" ]; then
        macos_refuse unsupported-option "$(solstone_msg 369)"
    fi

    SCRATCH_DIR=$(mktemp -d /var/tmp/solstone-macos-install.XXXXXX 2>/dev/null || mktemp -d /tmp/solstone-macos-install.XXXXXX) \
        || macos_refuse scratch-unavailable "$(solstone_msg 47)"
    MACOS_MOUNT_POINT=""
    MACOS_STAGE_ROOT=""
    trap macos_cleanup 0
    trap 'macos_refuse interrupted "$(solstone_msg 172)"' HUP INT TERM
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
                case "$mac_component" in journal|app) ;; *) macos_refuse unknown-component "$(solstone_msg 468 "$mac_component")" ;; esac
                case " $SELECTED_COMPONENTS " in *" $mac_component "*) ;; *) SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }${mac_component}" ;; esac
            done
            [ -n "$SELECTED_COMPONENTS" ] || macos_refuse missing-value "$(solstone_msg 275 "--components")"
            ;;
    esac
    REPORT_COMPONENTS="$SELECTED_COMPONENTS"
    for mac_component in $SELECTED_COMPONENTS; do
        macos_install_component "$mac_component"
    done
    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        macos_report_exit success dry-run-completed "$(solstone_msg 324)"
    fi
    macos_report_exit success installed "$(solstone_msg 348)"
}

validate_url_security() {
    u="$1"
    case "$u" in
        *@*)
            report_exit "refusal" "url-userinfo" "$(solstone_msg 475 "$u")"
            ;;
    esac

    case "$u" in
        *#*)
            report_exit "refusal" "url-fragment" "$(solstone_msg 474 "$u")"
            ;;
    esac

    case "$u" in
        https://*)
            host_part=$(echo "$u" | sed -E 's|^https://([^/:]+).*|\1|')
            case "$host_part" in
                updates.solstone.app|127.0.0.1|localhost|::1|\[::1\])
                    ;;
                *)
                    report_exit "refusal" "url-insecure" "$(solstone_msg 161 "HTTPS" "$host_part")"
                    ;;
            esac
            ;;
        http://*)
            host_part=$(echo "$u" | sed -E 's|^http://([^/:]+).*|\1|')
            case "$host_part" in
                127.0.0.1|localhost|::1|\[::1\])
                    ;;
                *)
                    report_exit "refusal" "url-insecure" "$(solstone_msg 158 "HTTP" "$u")"
                    ;;
            esac
            ;;
        *)
            report_exit "refusal" "url-security-invalid" "$(solstone_msg 472 "$u")"
            ;;
    esac
}

validate_origin() {
    case "$OPT_ORIGIN" in
        *@*)
            report_exit "refusal" "url-userinfo" "$(solstone_msg 475 "$OPT_ORIGIN")"
            ;;
        *#*)
            report_exit "refusal" "url-fragment" "$(solstone_msg 474 "$OPT_ORIGIN")"
            ;;
        https://updates.solstone.app)
            return 0
            ;;
        http://127.0.0.1:*)
            if [ "$TEST_SEAM" -ne 1 ]; then
                report_exit "refusal" "origin-invalid" "$(solstone_msg 325 "https://updates.solstone.app")"
            fi
            origin_port=${OPT_ORIGIN#http://127.0.0.1:}
            case "$origin_port" in
                ""|0|0*|*[!0123456789]*)
                    report_exit "refusal" "origin-invalid" "$(solstone_msg 190 "$OPT_ORIGIN")"
                    ;;
            esac
            if [ "${#origin_port}" -gt 5 ] || [ "$origin_port" -gt 65535 ]; then
                report_exit "refusal" "origin-invalid" "$(solstone_msg 190 "$OPT_ORIGIN")"
            fi
            return 0
            ;;
        http://*|https://*)
            report_exit "refusal" "url-insecure" "$(solstone_msg 294 "$OPT_ORIGIN")"
            ;;
        *)
            report_exit "refusal" "origin-invalid" "$(solstone_msg 189 "$OPT_ORIGIN")"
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
        report_exit "refusal" "schema-invalid" "$(solstone_msg 267)"
    fi
    if [ "$vci_schema" = "1" ]; then
        if [ -f "${vci_manifest_dir}/catalogue_revision" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 340 "catalogue_revision")"
        fi
        if ! is_bare_coordinate "$vci_version"; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 266)"
        fi
        if [ "$vci_version" != "$vci_resolved" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 265)"
        fi
    elif [ "$vci_schema" = "2" ]; then
        if [ ! -f "${vci_manifest_dir}/catalogue_revision" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 341 "catalogue_revision")"
        fi
        vci_rev=$(cat "${vci_manifest_dir}/catalogue_revision")
        case "$vci_rev" in
            ""|0|0*|*[!0123456789]*)
                report_exit "refusal" "schema-invalid" "$(solstone_msg 257 "catalogue_revision")"
                ;;
        esac
        if [ "${#vci_rev}" -gt 20 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 256 "catalogue_revision")"
        fi
        if ! is_canonical_version "$vci_version"; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 266)"
        fi
        vci_journal_ver=$(cat "${vci_manifest_dir}/components/journal/version" 2>/dev/null || true)
        if [ "$vci_version" != "$vci_journal_ver" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 342)"
        fi
        vci_derived="${vci_version}-r${vci_rev}"
        if [ "$vci_derived" != "$vci_resolved" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 255)"
        fi
    else
        report_exit "refusal" "schema-invalid" "$(solstone_msg 471 "schema_version" "$vci_schema")"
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
    case "$OPT_PREFIX" in /*) ;; *) report_exit refusal prefix-invalid "$(solstone_msg 277 "--prefix")" ;; esac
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
        *) report_exit "refusal" "lane-invalid" "$(solstone_msg 192 "$OPT_LANE")" ;;
    esac
    if [ -n "$OPT_VERSION" ] && ! is_catalogue_coordinate "$OPT_VERSION"; then
        report_exit "refusal" "version-invalid" "$(solstone_msg 191 "$OPT_VERSION")"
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
            report_exit "refusal" "schema-invalid" "$(solstone_msg 259 "$required_scalar")"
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
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 261)" ;;
    esac
    if [ "$manifest_lane" != "$OPT_LANE" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 260)"
    fi
    if [ "${#manifest_platform_key}" -ne 16 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 264)"
    fi
    case "$manifest_platform_key" in
        *[!0123456789ABCDEF]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 264)" ;;
    esac
    if [ "$manifest_platform_key" != "$PLATFORM_KEY_ID" ]; then
        report_exit "refusal" "pin-mismatch" "$(solstone_msg 263)"
    fi
    case "$manifest_min_revision" in
        ""|0|0*|*[!0123456789]*)
            report_exit "refusal" "schema-invalid" "$(solstone_msg 262)"
            ;;
    esac
    if [ "${#manifest_min_revision}" -gt 20 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 262)"
    fi
    if revision_is_older "$INSTALLER_REVISION" "$manifest_min_revision"; then
        report_exit "refusal" "revision-too-old" "$(solstone_msg 269 "$manifest_min_revision" "$INSTALLER_REVISION")"
    fi
}

enforce_file_limit() {
    limited_file="$1"
    byte_limit="$2"
    response_label="$3"
    file_bytes=$(wc -c < "$limited_file" 2>/dev/null) || file_bytes=0
    if [ "$file_bytes" -gt "$byte_limit" ]; then
        rm -f "$limited_file"
        report_exit "refusal" "response-too-large" "$(solstone_msg 333 "$response_label" "$byte_limit")"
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
    ') || report_exit "refusal" "latest-invalid" "$(solstone_msg 249)"
    RESOLVED_VERSION=$(dd if="$latest_path" bs=1 count="$latest_shape" 2>/dev/null)
    if ! is_catalogue_coordinate "$RESOLVED_VERSION"; then
        report_exit "refusal" "latest-invalid" "$(solstone_msg 248)"
    fi
}

fetch_file_with_redirect_check() {
    src_url="$1"
    dest_path="$2"
    max_bytes="${3:-}"
    response_label="${4:-$(solstone_msg 140)}"

    validate_url_security "$src_url"
    log_info "$(solstone_msg 142 "${src_url##*/}")"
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
                report_exit "refusal" "redirect-refused" "$(solstone_msg 329 "$src_url")"
            fi
            validate_url_security "$loc"
            case "$loc" in
                *\?*)
                    report_exit "refusal" "redirect-refused" "$(solstone_msg 330)"
                    ;;
            esac
            loc_authority=$(printf '%s\n' "$loc" | sed -E 's|^([^:]+://[^/]+).*$|\1|')
            if [ "$loc_authority" != "$init_authority" ]; then
                report_exit "refusal" "redirect-refused" "$(solstone_msg 330)"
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
                report_exit "refusal" "redirect-refused" "$(solstone_msg 272 "$hop2_code" "$loc")"
            fi
        else
            rm -f "$hdr_file" "$dest_path"
            if [ "$http_code" = "000" ]; then
                report_exit "refusal" "fetch-failed" "$(solstone_msg 52 "$src_url")"
            fi
            report_exit "refusal" "fetch-failed" "$(solstone_msg 159 "HTTP" "$http_code" "$src_url")"
        fi
    elif [ "$FETCH_TOOL" = "wget" ]; then
        if ! wget --no-config --tries=3 --waitretry=1 --retry-on-http-error=500,502,503,504 --connect-timeout=10 --timeout=120 --max-redirect=0 -q -O "$dest_path" "$src_url" 2>/dev/null; then
            report_exit "refusal" "fetch-failed" "$(solstone_msg 149 "$src_url")"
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
        report_exit "refusal" "digest-mismatch" "$(solstone_msg 352 "SHA256" "$file_path" "$expected_hex" "$actual_hex")"
    fi
}

verify_minisign_signature() {
    artifact_path="$1"
    sig_path="$2"
    pubkey="$3"

    if [ "$MINISIGN_MODE" = "builtin" ]; then
        if [ -z "$PQ_VERIFIER" ] || [ ! -f "$PQ_VERIFIER" ] || [ ! -x "$PQ_VERIFIER" ] || ! pq_check_root_provenance "$PQ_VERIFIER"; then
            report_exit refusal verifier-missing "$(solstone_msg 186 "solstone")"
        fi
        if ! "$PQ_VERIFIER" update --verify-minisig --pubkey "$pubkey" --file "$artifact_path" --sig "$sig_path" >/dev/null 2>&1; then
            report_exit "refusal" "signature-invalid" "$(solstone_msg 117 "$artifact_path")"
        fi
        return 0
    fi
    [ -x "$MINISIGN" ] || report_exit refusal verifier-missing "$(solstone_msg 270 "minisign")"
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
            report_exit "refusal" "missing-value" "$(solstone_msg 276 "$2" "--help")"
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
        report_exit "refusal" "response-too-large" "$(solstone_msg 333 "$psif_label" "$psif_max")"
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
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            fi
            set -- $(sed -n '1p' "$ipmv_file")
            if [ "$#" -ne 4 ] || { [ "$1" != "INSTALLED" ] && [ "$1" != "UNCONFIGURED" ]; } || [ "$2" != "solstone-journal" ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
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
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        return 0
    fi

    if command -v dpkg-query >/dev/null 2>&1; then
        ipmv_rc=0
        ipmv_raw=$(dpkg-query -W -f='${db:Status-Abbrev}\t${Version}\n' solstone-journal 2>/dev/null) || ipmv_rc=$?
        if [ "$ipmv_rc" -eq 0 ]; then
            ipmv_lines=$(printf '%s\n' "$ipmv_raw" | awk 'NF > 0 { c++ } END { print c + 0 }')
            [ "$ipmv_lines" -eq 1 ] \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            ipmv_st=$(printf '%s\n' "$ipmv_raw" | awk -F '\t' 'NR == 1 { gsub(/[[:space:]]+/, "", $1); print $1 }')
            ipmv_v=$(printf '%s\n' "$ipmv_raw" | awk -F '\t' 'NR == 1 { gsub(/[[:space:]]+/, "", $2); print $2 }')
            case "$ipmv_st" in
                ii|iU|iF|iW|it)
                    [ -n "$ipmv_v" ] \
                        || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
                    IPMV_ROUTE="deb"
                    IPMV_VER="$ipmv_v"
                    ;;
                rc) ;;
                *)
                    report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
                    ;;
            esac
        elif [ "$ipmv_rc" -ne 1 ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        fi
    fi

    if [ -z "$IPMV_ROUTE" ] && command -v rpm >/dev/null 2>&1; then
        ipmv_rc=0
        ipmv_raw=$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' solstone-journal 2>/dev/null) || ipmv_rc=$?
        if [ "$ipmv_rc" -eq 0 ]; then
            ipmv_lines=$(printf '%s\n' "$ipmv_raw" | awk 'NF > 0 { c++ } END { print c + 0 }')
            [ "$ipmv_lines" -eq 1 ] \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            IPMV_ROUTE="rpm"
            IPMV_VER=$(printf '%s\n' "$ipmv_raw" | awk 'NR == 1 { gsub(/[[:space:]]+/, "", $0); print $0 }')
            [ -n "$IPMV_VER" ] \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        elif [ "$ipmv_rc" -ne 1 ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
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
        || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
    IPMV_BIN=$(pq_canonicalize_executable /usr/bin/solstone) \
        || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
    pq_check_root_provenance "$IPMV_BIN" \
        || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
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

init_pq_mode() {
    ipm_explicit=0
    if [ -n "$OPT_PQ_VERIFIER" ] || [ -n "$OPT_PQ_TRUST" ] || [ -n "$OPT_PQ_OFFER" ] || [ -n "$OPT_PQ_STATE_DIR" ]; then
        if [ -z "$OPT_PQ_VERIFIER" ] || [ -z "$OPT_PQ_TRUST" ] || [ -z "$OPT_PQ_OFFER" ]; then
            report_exit "refusal" "missing-value" "$(solstone_msg 276 "--pq-verifier" "--help")"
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

    if [ "$ipm_explicit" -eq 1 ]; then
        if [ "$ipm_requires_prod_origin" -eq 1 ] && [ "$OPT_ORIGIN" != "https://updates.solstone.app" ]; then
            report_exit "refusal" "origin-invalid" "$(solstone_msg 325 "https://updates.solstone.app")"
        fi
        ipm_raw_verifier=$(pq_strip_trailing_slashes "$OPT_PQ_VERIFIER")
        if [ -z "$ipm_raw_verifier" ] || [ -L "$ipm_raw_verifier" ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        fi
        PQ_VERIFIER=$(pq_canonicalize_executable "$ipm_raw_verifier") \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        pq_check_root_provenance "$PQ_VERIFIER" \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"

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
        if [ "$ipm_pv_rc" -eq 0 ]; then
            pq_pkg_owns_verifier_path "$PQ_VERIFIER" "$IPMV_ROUTE" \
                || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        elif [ "$ipm_pv_rc" -eq 3 ]; then
            if [ "$ipm_exp_uid" -eq 0 ] || [ "$TEST_SEAM" -eq 0 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            fi
        elif [ "$ipm_pkg_rcpt_unusable" -eq 1 ] || [ "$ipm_pkg_records_journal" -eq 1 ]; then
            report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        elif [ "$ipm_is_pkg_ctx" -eq 1 ]; then
            if [ "$ipm_tree_rcpt_unusable" -eq 1 ] || [ "$ipm_recorded_jprefix_conflict" -eq 1 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            elif [ -n "$ipm_recorded_jprefix" ]; then
                pq_tree_owns_verifier_path "$PQ_VERIFIER" "$ipm_recorded_jprefix" \
                    || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
                ipm_bound_tree_prefix="$ipm_recorded_jprefix"
                ipm_bound_tree_lane="$ipm_recorded_jlane"
            elif [ "$ipm_tree_records_journal" -eq 1 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            elif [ "$ipm_explicit_pkg_route" -eq 0 ] && [ -n "$ipm_standalone_jprefix" ]; then
                pq_tree_owns_verifier_path "$PQ_VERIFIER" "$ipm_standalone_jprefix" \
                    || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
                ipm_bound_tree_prefix="$ipm_standalone_jprefix"
                ipm_bound_tree_lane="$ipm_standalone_lane"
            elif [ "$ipm_exp_uid" -eq 0 ] || [ "$TEST_SEAM" -eq 0 ]; then
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
            fi
        fi

        if [ -n "$ipm_bound_tree_lane" ] && [ "$ipm_bound_tree_lane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 384 "$ipm_bound_tree_prefix" "$ipm_bound_tree_lane" "--lane" "$ipm_bound_tree_lane")"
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
            report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        fi
    fi

    if [ "$ipm_hard_detected" -ne 0 ] && [ "$ipm_requires_prod_origin" -eq 1 ] && [ "$OPT_ORIGIN" != "https://updates.solstone.app" ]; then
        report_exit "refusal" "origin-invalid" "$(solstone_msg 325 "https://updates.solstone.app")"
    fi
    if [ -n "$ipm_locked_pkg_verifier" ]; then
        PQ_VERIFIER="$ipm_locked_pkg_verifier"
    else
        PQ_VERIFIER=$(pq_find_installed_verifier "$ipm_recorded_jprefix" "$ipm_standalone_jprefix") \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        if [ -n "$ipm_recorded_jprefix" ] && [ -n "$ipm_recorded_jlane" ] && [ "$ipm_recorded_jlane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 384 "$ipm_recorded_jprefix" "$ipm_recorded_jlane" "--lane" "$ipm_recorded_jlane")"
        elif [ -z "$ipm_recorded_jprefix" ] && [ -n "$ipm_standalone_jprefix" ] && [ -n "$ipm_standalone_lane" ] && [ "$ipm_standalone_lane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 384 "$ipm_standalone_jprefix" "$ipm_standalone_lane" "--lane" "$ipm_standalone_lane")"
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
                report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
                ;;
        esac
        if [ "$ipm_requires_prod_origin" -eq 1 ] && [ "$OPT_ORIGIN" != "https://updates.solstone.app" ]; then
            report_exit "refusal" "origin-invalid" "$(solstone_msg 325 "https://updates.solstone.app")"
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
        report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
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

    fetch_file_with_redirect_check "${j_origin}/${j_manifest_name}" "$j_manifest_file" 65536 "$(solstone_msg 232)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_manifest_name}" "$j_manifest_file"
    fetch_file_with_redirect_check "${j_origin}/${j_signature_name}" "$j_signature_file" 16384 "$(solstone_msg 236)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_signature_name}" "$j_signature_file"
    fetch_file_with_redirect_check "${j_origin}/${j_release_name}" "$j_release_file" 16384 "$(solstone_msg 242)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${j_release_name}" "$j_release_file"
    fetch_file_with_redirect_check "${j_origin}/${j_sums_name}" "$j_sums_file" 65536 "$(solstone_msg 215)"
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
        report_exit "refusal" "schema-invalid" "$(solstone_msg 233 "$j_err")"
    fi

    for j_required in product version target; do
        if [ ! -f "${j_manifest_root}/${j_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 234 "$j_required")"
        fi
    done
    j_product=$(read_plain_value "${j_manifest_root}/product")
    j_product=${j_product%x}
    j_native_version=$(read_plain_value "${j_manifest_root}/version")
    j_native_version=${j_native_version%x}
    j_native_target=$(read_plain_value "${j_manifest_root}/target")
    j_native_target=${j_native_target%x}
    if [ "$j_product" != "solstone-journal" ] || [ "$j_native_version" != "$j_version" ] || [ "$j_native_target" != "$j_target" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 231)"
    fi

    j_selected_name=$(read_plain_value "${manifest_dir}/components/journal/arches/${HOST_ARCH}/${check_var}/filename")
    j_selected_name=${j_selected_name%x}
    j_selected_sha=$(read_plain_value "${manifest_dir}/components/journal/arches/${HOST_ARCH}/${check_var}/sha256")
    j_selected_sha=${j_selected_sha%x}
    case "$check_var" in
        tree) j_expected_name="${j_base}.tar.gz" ;;
        deb) j_expected_name="${j_base}.deb" ;;
        rpm) j_expected_name="${j_base}.rpm" ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 245)" ;;
    esac
    if [ "$j_selected_name" != "$j_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 244)"
    fi
    j_bootstrap_url=$(read_plain_value "${manifest_dir}/components/journal/provenance/bootstrap/url")
    j_bootstrap_url=${j_bootstrap_url%x}
    j_bootstrap_name=${j_bootstrap_url##*/}

    for j_name in "$j_selected_name" "$j_release_name" "$j_sums_name" "$j_bootstrap_name"; do
        j_name_path=$(journal_name_path "$j_name")
        if [ ! -f "${j_manifest_root}/files/${j_name_path}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 235 "$j_name")"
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
        report_exit "refusal" "release-coherence" "$(solstone_msg 230)"
    fi
    verify_sha256 "$j_sums_file" "$j_sums_native_sha"

    j_sums_err="${SCRATCH_DIR}/journal-sums.err"
    if ! awk -f "${SCRATCH_DIR}/parse_journal_sums.awk" "$j_sums_file" 2>"$j_sums_err"; then
        j_err=$(head -n 1 "$j_sums_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 217 "$j_err")"
    fi
    for j_name in "$j_selected_name" "$j_release_name" "$j_bootstrap_name"; do
        j_sum_value=$(awk -v wanted="$j_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
        if [ -z "$j_sum_value" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 218 "$j_name")"
        fi
    done
    j_selected_sum_sha=$(awk -v wanted="$j_selected_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
    j_release_sum_sha=$(awk -v wanted="$j_release_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
    j_bootstrap_sum_sha=$(awk -v wanted="$j_bootstrap_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$j_sums_file")
    if [ "$j_selected_sum_sha" != "$j_selected_sha" ] || [ "$j_release_sum_sha" != "$j_release_sha" ] || [ "$j_bootstrap_sum_sha" != "$j_bootstrap_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 216)"
    fi

    j_release_err="${SCRATCH_DIR}/journal-release.err"
    if ! awk -v out_dir="$j_release_root" -f "${SCRATCH_DIR}/parse_journal_release.awk" "$j_release_file" 2>"$j_release_err"; then
        j_err=$(head -n 1 "$j_release_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 243 "$j_err")"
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
        report_exit "refusal" "release-coherence" "$(solstone_msg 240)"
    fi

    j_release_commit=$(read_plain_value "${j_release_root}/commit")
    j_release_commit=${j_release_commit%x}
    j_release_lock=$(read_plain_value "${j_release_root}/lock_sha256")
    j_release_lock=${j_release_lock%x}
    case "$j_release_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 238)" ;;
    esac
    if [ "${#j_release_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 238)"
    fi
    case "$j_release_lock" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 241)" ;;
    esac
    if [ "${#j_release_lock}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 241)"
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
            report_exit "refusal" "release-coherence" "$(solstone_msg 239 "$j_field")"
        fi
    done
    j_min_bootstrap=$(read_plain_value "${j_release_root}/min_bootstrap_revision")
    j_min_bootstrap=${j_min_bootstrap%x}
    case "$j_min_bootstrap" in
        ""|0|0*|*[!0123456789]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 229)" ;;
    esac
    if [ "${#j_min_bootstrap}" -gt 20 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 229)"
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
        *) report_exit "refusal" "unsupported-arch" "$(solstone_msg 469 "$HOST_ARCH")" ;;
    esac
    d_base="solstone-linux-${d_version}-linux-${HOST_ARCH}"
    d_manifest_name="${d_base}.rust-release-manifest.json"
    d_signature_name="${d_manifest_name}.minisig"
    d_origin="${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}"
    d_manifest_file="${SCRATCH_DIR}/${d_manifest_name}"
    d_signature_file="${SCRATCH_DIR}/${d_signature_name}"

    fetch_file_with_redirect_check "${d_origin}/${d_manifest_name}" "$d_manifest_file" 65536 "$(solstone_msg 127)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/${d_manifest_name}" "$d_manifest_file"
    fetch_file_with_redirect_check "${d_origin}/${d_signature_name}" "$d_signature_file" 16384 "$(solstone_msg 133)"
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
        report_exit "refusal" "schema-invalid" "$(solstone_msg 129 "$d_err")"
    fi

    for d_required in schema_version product version source_commit source_dirty cargo_lock_sha256 target/kind target/triple target/profile artifacts/_is_list; do
        if [ ! -f "${d_manifest_root}/${d_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 130 "$d_required")"
        fi
    done

    d_schema=$(read_plain_value "${d_manifest_root}/schema_version")
    d_schema=${d_schema%x}
    if [ "$d_schema" != "1" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 132 "schema_version")"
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
        report_exit "refusal" "release-coherence" "$(solstone_msg 126)"
    fi

    d_source_commit=$(read_plain_value "${d_manifest_root}/source_commit")
    d_source_commit=${d_source_commit%x}
    d_lock_sha=$(read_plain_value "${d_manifest_root}/cargo_lock_sha256")
    d_lock_sha=${d_lock_sha%x}
    case "$d_source_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 137)" ;;
    esac
    if [ "${#d_source_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 137)"
    fi
    case "$d_lock_sha" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 124)" ;;
    esac
    if [ "${#d_lock_sha}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 124)"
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
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 135)" ;;
    esac
    if [ "$d_selected_name" != "$d_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 134)"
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
                report_exit "refusal" "schema-invalid" "$(solstone_msg 128)"
            fi
            d_selected_matches=$((d_selected_matches + 1))
            if [ "$d_item_sha" != "$d_selected_sha" ] || [ "$d_item_bytes" != "$d_selected_bytes" ]; then
                report_exit "refusal" "release-coherence" "$(solstone_msg 125)"
            fi
        fi
        d_index=$((d_index + 1))
    done
    if [ "$d_selected_matches" -eq 0 ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 131)"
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
        *) report_exit "refusal" "unsupported-arch" "$(solstone_msg 470 "$HOST_ARCH")" ;;
    esac
    t_target_name="solstone-tmux-${t_version}-${t_rust_target}.target.json"
    t_origin="${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}"
    t_sums_file="${SCRATCH_DIR}/SHA256SUMS"
    t_signature_file="${SCRATCH_DIR}/SHA256SUMS.minisig"
    t_target_file="${SCRATCH_DIR}/${t_target_name}"

    fetch_file_with_redirect_check "${t_origin}/SHA256SUMS" "$t_sums_file" 65536 "$(solstone_msg 424)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/SHA256SUMS" "$t_sums_file"
    fetch_file_with_redirect_check "${t_origin}/SHA256SUMS.minisig" "$t_signature_file" 16384 "$(solstone_msg 427)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/SHA256SUMS.minisig" "$t_signature_file"
    fetch_file_with_redirect_check "${t_origin}/${t_target_name}" "$t_target_file" 65536 "$(solstone_msg 437)"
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
        report_exit "refusal" "schema-invalid" "$(solstone_msg 425 "$t_err")"
    fi

    t_target_sum=$(awk -v wanted="$t_target_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$t_sums_file")
    if [ -z "$t_target_sum" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 426 "$t_target_name")"
    fi
    if [ "$t_target_sum" != "$t_target_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 439)"
    fi

    t_parse_err="${SCRATCH_DIR}/tmux-target.err"
    if ! awk -v schema_mode=tmux -v out_dir="$t_target_root" -f "${SCRATCH_DIR}/parse_manifest.awk" "$t_target_file" 2>"$t_parse_err"; then
        t_err=$(head -n 1 "$t_parse_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 440 "$t_err")"
    fi
    for t_required in schema_version product_version source_commit rust_target executable/name executable/sha256 artifacts/_is_list; do
        if [ ! -f "${t_target_root}/${t_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 441 "$t_required")"
        fi
    done

    t_schema=$(read_plain_value "${t_target_root}/schema_version")
    t_schema=${t_schema%x}
    if [ "$t_schema" != "1" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 443 "schema_version")"
    fi
    t_native_version=$(read_plain_value "${t_target_root}/product_version")
    t_native_version=${t_native_version%x}
    t_native_target=$(read_plain_value "${t_target_root}/rust_target")
    t_native_target=${t_native_target%x}
    if [ "$t_native_version" != "$t_version" ] || [ "$t_native_target" != "$t_rust_target" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 430)"
    fi

    t_source_commit=$(read_plain_value "${t_target_root}/source_commit")
    t_source_commit=${t_source_commit%x}
    case "$t_source_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 435)" ;;
    esac
    if [ "${#t_source_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 435)"
    fi

    t_selected_name=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/filename")
    t_selected_name=${t_selected_name%x}
    t_selected_sha=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/sha256")
    t_selected_sha=${t_selected_sha%x}
    case "$check_var" in
        tree) t_expected_name="solstone-tmux-${t_version}-${HOST_ARCH}-linux.tar.gz" ;;
        deb) t_expected_name="solstone-tmux_${t_version}_${t_deb_arch}.deb" ;;
        rpm) t_expected_name="solstone-tmux-${t_version}-1.${t_rpm_arch}.rpm" ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 433)" ;;
    esac
    if [ "$t_selected_name" != "$t_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 432)"
    fi
    t_selected_sum=$(awk -v wanted="$t_selected_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$t_sums_file")
    if [ -z "$t_selected_sum" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 426 "$t_selected_name")"
    fi
    if [ "$t_selected_sum" != "$t_selected_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 431)"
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
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 428)" ;;
    esac
    if [ "${#t_exec_sha}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 428)"
    fi
    if [ "$t_exec_name" != "solstone-tmux" ] || [ "$t_exec_name" != "$t_platform_exec_name" ] \
        || { [ "$check_var" = tree ] && [ "$t_exec_sha" != "$t_platform_exec_sha" ]; }; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 429)"
    fi

    t_artifact_count=$(read_plain_value "${t_target_root}/artifacts/_is_list")
    t_artifact_count=${t_artifact_count%x}
    case "$t_artifact_count" in
        ""|*[!0123456789]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 423)" ;;
    esac
    t_index=0
    t_selected_matches=0
    while [ "$t_index" -lt "$t_artifact_count" ]; do
        t_item_root="${t_target_root}/artifacts/${t_index}"
        for t_field in name sha256; do
            if [ ! -f "${t_item_root}/${t_field}" ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 422 "$t_field")"
            fi
        done
        t_item_name=$(read_plain_value "${t_item_root}/name")
        t_item_name=${t_item_name%x}
        t_item_sha=$(read_plain_value "${t_item_root}/sha256")
        t_item_sha=${t_item_sha%x}
        case "$t_item_sha" in
            *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 421)" ;;
        esac
        if [ "${#t_item_sha}" -ne 64 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 421)"
        fi
        if [ "$t_item_name" = "$t_selected_name" ]; then
            if [ "$t_selected_matches" -ne 0 ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 438)"
            fi
            t_selected_matches=$((t_selected_matches + 1))
            if [ "$t_item_sha" != "$t_selected_sha" ]; then
                report_exit "refusal" "release-coherence" "$(solstone_msg 436)"
            fi
        fi
        t_index=$((t_index + 1))
    done
    if [ "$t_selected_matches" -eq 0 ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 442)"
    fi
}

acquire_installer_locks() {
    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        return 0
    fi

    if ! command -v flock >/dev/null 2>&1; then
        refuse_missing_prerequisite "lock-tool-missing" one flock util-linux "$(solstone_msg 197)"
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

        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 353 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 1 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 5 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 8 > /dev/tty)
        ism_tries=0
        while :; do
            (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 344 "Enter" > /dev/tty)
            read -r choice < /dev/tty \
                || report_exit "refusal" "invalid-selection" "$(solstone_msg 282 "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop")"
            case "$choice" in
                1) OPT_COMPONENTS="all"; return 0 ;;
                ""|2) OPT_COMPONENTS="journal"; return 0 ;;
                3) OPT_COMPONENTS="desktop"; return 0 ;;
            esac
            ism_tries=$((ism_tries + 1))
            [ "$ism_tries" -lt 3 ] \
                || report_exit "refusal" "invalid-selection" "$(solstone_msg 188 "$choice" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop")"
            (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 195 "$choice" > /dev/tty)
        done
        return 0
    fi

    if [ "$OPT_NON_INTERACTIVE" -eq 1 ] || [ "$OPT_JSON" -eq 1 ]; then
        report_exit refusal no-selection "$(solstone_msg 33 "--components" "journal" "cli" "desktop" "tmux" "all" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal")"
    fi

    if ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
        report_exit refusal no-selection "$(solstone_msg 33 "--components" "journal" "cli" "desktop" "tmux" "all" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal")"
    fi

    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 353 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 2 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 5 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 6 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 9 > /dev/tty)
    ism_tries=0
    while :; do
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 345 "Enter" > /dev/tty)
        read -r choice < /dev/tty \
            || report_exit "refusal" "invalid-selection" "$(solstone_msg 282 "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop, tmux")"
        case "$choice" in
            1) OPT_COMPONENTS="all"; return 0 ;;
            ""|2) OPT_COMPONENTS="journal"; return 0 ;;
            3) OPT_COMPONENTS="desktop"; return 0 ;;
            4) OPT_COMPONENTS="tmux"; return 0 ;;
        esac
        ism_tries=$((ism_tries + 1))
        [ "$ism_tries" -lt 3 ] \
            || report_exit "refusal" "invalid-selection" "$(solstone_msg 188 "$choice" "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop, tmux")"
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 195 "$choice" > /dev/tty)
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
    verify_pkg_helper_integrity || report_exit "refusal" "helper-missing" "$(solstone_msg 302 "$helper_bin")"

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
        command -v sudo >/dev/null 2>&1 || report_exit refusal privilege-required "$(solstone_msg 305 "sudo")"
        if [ "$OPT_NON_INTERACTIVE" -eq 0 ] && [ "$OPT_JSON" -eq 0 ] && [ -t 0 ]; then
            sudo -v || report_exit refusal privilege-required "$(solstone_msg 366 "sudo")"
        fi
        sudo_prefix="sudo -n "
    fi
    if ! ping_res=$(printf "PING\n" | run_pkg_helper 2>/dev/null); then
        package_protocol_failure "$ping_res" "privilege-required" "$(solstone_msg 304 "sudo" "sudo -v")"
    fi
    [ "$ping_res" = "PONG" ] || package_protocol_failure "$ping_res" "privilege-required" "$(solstone_msg 301)"
    if ! sweep_res=$(printf "SWEEP_PKG_STAGE %s\n" "$$" | run_pkg_helper 2>/dev/null); then
        case "$sweep_res" in
            ERROR:*)
                package_protocol_failure "$sweep_res" "package-install-failed" "$(solstone_msg 301)"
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
            [ $# -eq 1 ] || report_exit "refusal" "query-malformed" "$(solstone_msg 309)"
            ;;
        INSTALLED|CONFIG_FILES|UNCONFIGURED)
            if [ $# -ne 4 ] || [ "$PQUERY_NAME" != "$pqc_name" ]; then
                report_exit "refusal" "query-malformed" "$(solstone_msg 310)"
            fi
            ;;
        *) report_exit "refusal" "query-malformed" "$(solstone_msg 311)" ;;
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
            report_exit "refusal" "digest-mismatch" "$(solstone_msg 296)"
            ;;
    esac
    plan_req="PLAN_PKG $PKG_VARIANT $pfi_path $PC_SHA $PC_BYTES $$"
    [ -z "${PKG_EXTRA_OPT:-}" ] || plan_req="$plan_req $PKG_EXTRA_OPT"
    if ! PPLAN_OUT=$(printf "%s\n" "$plan_req" | run_pkg_helper); then
        package_protocol_failure "$PPLAN_OUT" "package-install-failed" "$(solstone_msg 300 "$PC_FILENAME")"
    fi
    case "$PPLAN_OUT" in
        ERROR:*)
            package_protocol_failure "$PPLAN_OUT" "package-install-failed" "$(solstone_msg 300 "$PC_FILENAME")"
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
        report_exit "refusal" "plan-invalid" "$(solstone_msg 296)"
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
            package_command_declined consent-required "$(solstone_msg 295)"
        elif ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
            package_command_declined consent-required "$(solstone_msg 295)"
        else
            if [ "$consent_to_tty" -eq 1 ]; then
                printf '%s\n' "$(SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 339 "yes" "no")" > /dev/tty
            else
                printf '%s\n' "$(solstone_msg 339 "yes" "no")" >&2
            fi
            if read -r consent_reply < /dev/tty; then
                package_reply_is_yes "$consent_reply" \
                    || package_command_declined consent-declined "$(solstone_msg 297)"
            else
                package_command_declined consent-required "$(solstone_msg 295)"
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
        package_protocol_failure "$PINSTALL_OUT" "package-install-failed" "$(solstone_msg 157 "$PC_FILENAME")"
    fi
    ACTIVE_STAGED_PKG=""
    PC_PUBLISH_INTENDED=0
    package_query_current "$PC_NAME"
    if [ "$PQUERY_STATE" != "INSTALLED" ] || [ "$PQUERY_NAME" != "$PC_NAME" ] \
        || [ "$PQUERY_VERSION" != "$PC_VERSION" ] || [ "$PQUERY_ARCH" != "$PC_ARCH" ]; then
        mark_mutation_ambiguous
        report_exit "refusal" "package-install-failed" "$(solstone_msg 183 "$PC_NAME")"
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
            MOVE_ROOT_MESSAGE="$(solstone_msg 357)"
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
    [ -x "$pas_binary" ] || report_exit refusal setup-failed "$(solstone_msg 307 "$pas_binary")"
    "$pas_binary" "$pas_action" >&2 || report_exit refusal setup-failed "$(solstone_msg 349 "$pas_role")"
}

package_run_setup() {
    case "$PC_ROLE" in
        desktop|tmux)
            [ "$OPT_NO_START" -eq 1 ] || package_app_service "$PC_ROLE" install-service
            return 0 ;;
    esac
    [ "$PC_ROLE" = "journal" ] || return 0
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_PKG_DB:-}" ]; then
        [ -n "${SOLSTONE_FAKE_ROOT:-}" ] || report_exit "refusal" "setup-failed" "$(solstone_msg 150)"
        JOURNAL_LAUNCHER=$(installed_journal_launcher "$PC_VERSION" "${SOLSTONE_FAKE_ROOT}/usr/bin")
    else
        JOURNAL_LAUNCHER=$(installed_journal_launcher "$PC_VERSION" /usr/bin)
    fi
    [ -x "$JOURNAL_LAUNCHER" ] || report_exit "refusal" "setup-failed" "$(solstone_msg 306)"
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
        report_exit "refusal" "setup-failed" "$(journal_models_unfinished_message "$JOURNAL_COMMAND" "$(solstone_msg 338 "install.sh")")"
    fi
    report_exit "refusal" "setup-failed" "$(solstone_msg 246 "install.sh" "$JOURNAL_COMMAND" "install-models --variant auto")"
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
    printf '%s' "$(solstone_msg 389 "$1" "install-models --variant auto" "$2")"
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
            || report_exit "refusal" "query-unavailable" "$(solstone_msg 143 "dpkg")"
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

    pjd_tree_rcpt=$(tree_receipt_path)
    if [ -f "$pjd_tree_rcpt" ] && [ ! -L "$pjd_tree_rcpt" ] && [ -r "$pjd_tree_rcpt" ]; then
        pjd_tree_coord=$(receipt_value "$pjd_tree_rcpt" solstone platform_version 2>/dev/null || true)
        if [ -n "$pjd_tree_coord" ] && coordinate_is_older "$RESOLVED_VERSION" "$pjd_tree_coord"; then
            report_exit refusal downgrade-refused "$(solstone_msg 139 "$RESOLVED_VERSION" "$pjd_tree_coord" "--version")"
        fi
    fi
    pjd_pkg_rcpt=$(package_receipt_path)
    if [ -f "$pjd_pkg_rcpt" ] && [ ! -L "$pjd_pkg_rcpt" ] && [ -r "$pjd_pkg_rcpt" ] \
        && ! package_receipt_records_nothing "$pjd_pkg_rcpt"; then
        pjd_pkg_coord=$(receipt_value "$pjd_pkg_rcpt" solstone platform_version 2>/dev/null || true)
        if [ -n "$pjd_pkg_coord" ] && coordinate_is_older "$RESOLVED_VERSION" "$pjd_pkg_coord"; then
            report_exit refusal downgrade-refused "$(solstone_msg 139 "$RESOLVED_VERSION" "$pjd_pkg_coord" "--version")"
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
            report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_package_version" "$PPROBE_VERSION" "--version")"
        fi
        if [ -f "$pjd_pkg_rcpt" ] && [ ! -L "$pjd_pkg_rcpt" ] && [ -r "$pjd_pkg_rcpt" ]; then
            pjd_rec_pver=$(receipt_value "$pjd_pkg_rcpt" "component:${pjd_pcomp}" package_version 2>/dev/null || true)
            if [ -n "$pjd_rec_pver" ] && package_candidate_is_older "$pjd_rec_pver" "$pjd_package_version"; then
                report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_package_version" "$pjd_rec_pver" "--version")"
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
                report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_version" "$STANDALONE_VERSION" "--version")"
            fi
        else
            TREE_JOURNAL_VERSION=""
            tree_component_authority "$pjd_role" complete
            if [ -n "$TREE_JOURNAL_VERSION" ] && semver_is_older "$pjd_version" "$TREE_JOURNAL_VERSION"; then
                report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_version" "$TREE_JOURNAL_VERSION" "--version")"
            fi
        fi
        pjd_native_jver=$(plain_receipt_value "${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt" journal_version 2>/dev/null || true)
        if [ -n "$pjd_native_jver" ] && semver_is_older "$pjd_version" "$pjd_native_jver"; then
            report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_version" "$pjd_native_jver" "--version")"
        fi
    elif [ "$PQ_ACTIVE" -eq 1 ] && [ -f "$pjd_tree_rcpt" ] && [ ! -L "$pjd_tree_rcpt" ] && [ -r "$pjd_tree_rcpt" ]; then
        for pjd_rec_role in journal cli; do
            pjd_rec_jver=$(receipt_value "$pjd_tree_rcpt" "component:${pjd_rec_role}" version 2>/dev/null || true)
            if [ -n "$pjd_rec_jver" ] && semver_is_older "$pjd_version" "$pjd_rec_jver"; then
                report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_version" "$pjd_rec_jver" "--version")"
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
            report_exit refusal downgrade-refused "$(solstone_msg 139 "$pjd_desktop_version" "$pjd_inst_dver" "--version")"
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
            || report_exit "refusal" "ownership-unknown" "$(solstone_msg 453 "$rpsp_component")"
        case "$rpsp_policy" in 0|1) ;; *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 451 "$rpsp_component")" ;; esac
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
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 455)"
    fi
    if ! tca_role=$(receipt_value "$tca_receipt" "component:${tca_component}" role 2>/dev/null); then
        return 0
    fi
    TREE_CLAIM=1
    tca_route=$(receipt_value "$tca_receipt" "component:${tca_component}" route 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
    tca_prefix=$(receipt_value "$tca_receipt" "component:${tca_component}" prefix 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
    tca_arch=$(receipt_value "$tca_receipt" "component:${tca_component}" arch 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
    tca_version=$(receipt_value "$tca_receipt" "component:${tca_component}" version 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
    tca_status=$(receipt_value "$tca_receipt" "component:${tca_component}" status 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
    tca_versions="$tca_version"
    case "$tca_status:$tca_component" in
        installed:*) ;;
        pending:journal|pending:cli)
            tca_prior=$(receipt_value "$tca_receipt" "component:${tca_component}" prior_version 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            [ -z "$tca_prior" ] || tca_versions="$tca_versions $tca_prior"
            ;;
        *) tca_status=invalid ;;
    esac
    tca_owned_prefix="$OPT_PREFIX"
    case "$tca_component" in journal|cli) tca_owned_prefix="${JOURNAL_PREFIX:-$OPT_PREFIX}" ;; esac
    if [ "$tca_role" != "$tca_component" ] || [ "$tca_route" != "tree" ] \
        || [ "$tca_prefix" != "$tca_owned_prefix" ] || [ "$tca_arch" != "$HOST_ARCH" ] \
        || [ "$tca_status" = invalid ] || [ -z "$tca_version" ]; then
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 450 "$tca_component")"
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
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 225)"
                fi
                tca_native_version=$(plain_receipt_value "$tca_native" journal_version 2>/dev/null || true)
                if [ "$(plain_receipt_value "$tca_native" route 2>/dev/null || true)" != "tree" ] \
                    || [ "$(plain_receipt_value "$tca_native" role 2>/dev/null || true)" != "$tca_component" ] \
                    || ! case " $tca_versions " in *" $tca_native_version "*) [ -n "$tca_native_version" ] ;; *) false ;; esac; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 225)"
                fi
            fi
            if [ -e "$tca_current" ] || [ -L "$tca_current" ]; then
                [ -L "$tca_current" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 221)"
                tca_link=$(readlink "$tca_current") || report_exit "refusal" "ownership-unknown" "$(solstone_msg 222)"
                case "$tca_link" in versions/*) ;; *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 223)" ;; esac
                tca_entry=${tca_link#versions/}
                case "$tca_entry" in ''|.|..|*/*) report_exit refusal ownership-unknown "$(solstone_msg 223)" ;; esac
                if [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/versions" ] || [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/${tca_link}" ] \
                    || [ -L "${JOURNAL_PREFIX:-$OPT_PREFIX}/${tca_link}/bin" ] || [ -L "$tca_public" ]; then
                    report_exit refusal ownership-unknown "$(solstone_msg 237)"
                fi
                if [ ! -d "${JOURNAL_PREFIX:-$OPT_PREFIX}/${tca_link}" ] && [ "$tca_mode" != "removal" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 224)"
                fi
            fi
            if [ -e "$tca_public" ] || [ -L "$tca_public" ]; then
                [ -x "$tca_public" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 227)"
                tca_entry_version=${tca_entry%%-*}
                case " $tca_versions " in
                    *" $tca_entry_version "*) TREE_JOURNAL_VERSION="$tca_entry_version" ;;
                    *) TREE_JOURNAL_VERSION="$tca_native_version" ;;
                esac
                if [ "$(installed_journal_command "$TREE_JOURNAL_VERSION")" != journal ]; then
                    tca_canonical="${tca_public%/*}/solstone"
                    if [ ! -x "$tca_canonical" ] || [ -L "$tca_canonical" ]; then
                        report_exit refusal ownership-unknown "$(solstone_msg 220)"
                    fi
                fi
                if [ "$(plain_receipt_value "$tca_native" signature_verification 2>/dev/null || true)" != skipped ]; then
                    tca_output=$(run_installed_journal "${tca_public%/*}" "$TREE_JOURNAL_VERSION" --version 2>/dev/null || run_installed_journal "${tca_public%/*}" "$TREE_JOURNAL_VERSION" 2>/dev/null || true)
                    printf '%s\n' "$tca_output" | awk -v wanted=" $tca_versions " '{ for (i=1; i<=NF; i++) if (index(wanted, " " $i " ")) found=1 } END { exit !found }' \
                        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 228)"
                elif [ "$tca_mode" = removal ]; then
                    report_exit refusal signature-invalid "$(solstone_msg 478)"
                fi
            fi
            ;;
        desktop|tmux)
            tca_current=$(receipt_value "$tca_receipt" "component:${tca_component}" current 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            tca_target=$(receipt_value "$tca_receipt" "component:${tca_component}" current_target 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            tca_public=$(receipt_value "$tca_receipt" "component:${tca_component}" public_path 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            tca_rel=$(receipt_value "$tca_receipt" "component:${tca_component}" executable_relpath 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            tca_sha=$(receipt_value "$tca_receipt" "component:${tca_component}" executable_sha256 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
            if [ "${catalogue_has_tmux:-1}" -eq 0 ] && [ "$tca_component" = "tmux" ]; then
                tca_name=$(basename "$tca_public")
            else
                tca_name=$(cat "${manifest_dir}/components/${tca_component}/arches/${HOST_ARCH}/tree/executable/name")
            fi
            tca_root="${OPT_PREFIX}/opt/solstone/${tca_component}"
            case "$tca_target" in ''|*/*|.|..) report_exit "refusal" "ownership-unknown" "$(solstone_msg 449 "$tca_component")" ;; esac
            app_tree_relpath_valid "$tca_component" "$tca_version" "$tca_arch" "$tca_name" "$tca_rel" \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 448 "$tca_component")"
            if [ "$tca_current" != "${tca_root}/current" ] || [ "$tca_public" != "${OPT_PREFIX}/bin/${tca_name}" ]; then
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            fi
            tca_dest="${tca_root}/${tca_target}"
            tca_exec="${tca_dest}/${tca_rel}"
            app_tree_path_unlinked "$tca_dest" "$tca_rel" \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 146 "$tca_component")"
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
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 320 "$tca_component")"
                fi
            fi
            if [ -e "$tca_public" ] || [ -L "$tca_public" ]; then
                if [ ! -L "$tca_public" ] || [ "$(readlink "$tca_public")" != "${tca_current}/${tca_rel}" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 327 "$tca_component")"
                fi
            fi
            if [ -e "$tca_exec" ] || [ -L "$tca_exec" ]; then
                if [ ! -f "$tca_exec" ] || [ -L "$tca_exec" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 146 "$tca_component")"
                fi
                [ "$(sha256sum "$tca_exec" | awk '{print $1}')" = "$tca_sha" ] \
                    || report_exit "refusal" "ownership-unknown" "$(solstone_msg 145 "$tca_component")"
            fi
            tca_required=4
            ;;
    esac
    if [ "$tca_mode" = "complete" ] && [ "$tca_present" -lt "$tca_required" ]; then
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 459 "$tca_component")"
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
    report_exit refusal standalone-unverified "$(solstone_msg 383 "$STANDALONE_PREFIX" "$1" "https://github.com/solpbc/solstone/blob/main/INSTALL.md")"
}

detect_standalone_journal() {
    dsj_wanted="$1"
    dsj_prefix="$STANDALONE_PREFIX"
    dsj_receipt="${dsj_prefix}/install-receipt"
    if [ -L "$dsj_receipt" ] || [ ! -f "$dsj_receipt" ] || [ ! -r "$dsj_receipt" ]; then
        standalone_refuse "$(solstone_msg 206)"
    fi
    [ "$(wc -c < "$dsj_receipt" | tr -d '[:space:]')" -le 4096 ] || standalone_refuse "$(solstone_msg 208)"
    for dsj_key in schema_version journal_version lane origin route signature_verification role service_policy setup_status; do
        plain_receipt_value "$dsj_receipt" "$dsj_key" >/dev/null 2>&1 \
            || standalone_refuse "$(solstone_msg 205 "$dsj_key")"
    done
    dsj_version=$(plain_receipt_value "$dsj_receipt" journal_version)
    dsj_lane=$(plain_receipt_value "$dsj_receipt" lane)
    dsj_role=$(plain_receipt_value "$dsj_receipt" role)
    dsj_signature=$(plain_receipt_value "$dsj_receipt" signature_verification)
    dsj_policy=$(plain_receipt_value "$dsj_receipt" service_policy)
    dsj_setup=$(plain_receipt_value "$dsj_receipt" setup_status)
    [ "$(plain_receipt_value "$dsj_receipt" schema_version)" = 1 ] || standalone_refuse "$(solstone_msg 204)"
    [ "$(plain_receipt_value "$dsj_receipt" route)" = tree ] || standalone_refuse "$(solstone_msg 207)"
    [ "$(plain_receipt_value "$dsj_receipt" origin)" = "$OPT_ORIGIN" ] || standalone_refuse "$(solstone_msg 200 "$OPT_ORIGIN")"
    case "$dsj_signature" in verified|skipped) ;; *) standalone_refuse "$(solstone_msg 203)" ;; esac
    case "$dsj_role:$dsj_setup:$dsj_policy" in
        journal:complete:start|journal:complete:no-start|journal:pending:start|journal:pending:no-start|journal:pending:none|cli:not-applicable:none) ;;
        *) standalone_refuse "$(solstone_msg 210)" ;;
    esac
    is_canonical_version "$dsj_version" || standalone_refuse "$(solstone_msg 209)"
    case "$dsj_lane" in
        release|staging|dev) ;;
        *) standalone_refuse "$(solstone_msg 211)" ;;
    esac
    if [ "$dsj_lane" != "$OPT_LANE" ] && [ "$OPT_LANE_EXPLICIT" -eq 0 ]; then
        report_exit refusal lane-mismatch "$(solstone_msg 384 "$dsj_prefix" "$dsj_lane" "--lane" "$dsj_lane")"
    fi
    if [ -n "$dsj_wanted" ] && [ "$dsj_wanted" != "$dsj_role" ]; then
        report_exit refusal role-conflict "$(solstone_msg 385 "$dsj_prefix" "$dsj_role" "--components" "$dsj_role")"
    fi
    if [ -L "${dsj_prefix}/versions" ] || [ ! -d "${dsj_prefix}/versions" ] || [ ! -L "${dsj_prefix}/current" ]; then
        standalone_refuse "$(solstone_msg 214)"
    fi
    dsj_link=$(readlink "${dsj_prefix}/current") || standalone_refuse "$(solstone_msg 201)"
    case "$dsj_link" in versions/*) ;; *) standalone_refuse "$(solstone_msg 202)" ;; esac
    dsj_entry=${dsj_link#versions/}
    case "$dsj_entry" in ''|.|..|*/*) standalone_refuse "$(solstone_msg 202)" ;; esac
    dsj_dest="${dsj_prefix}/versions/${dsj_entry}"
    if [ -L "$dsj_dest" ] || [ ! -d "$dsj_dest" ] || [ -L "${dsj_dest}/bin" ]; then
        standalone_refuse "$(solstone_msg 409)"
    fi
    for dsj_file in .release .archive-sha256; do
        if [ -L "${dsj_dest}/${dsj_file}" ] || [ ! -f "${dsj_dest}/${dsj_file}" ]; then
            standalone_refuse "$(solstone_msg 408 "$dsj_file")"
        fi
    done
    dsj_digest=$(cat "${dsj_dest}/.archive-sha256")
    case "$dsj_digest" in *[!0123456789abcdef]*|'') standalone_refuse "$(solstone_msg 407)" ;; esac
    [ "${#dsj_digest}" -eq 64 ] || standalone_refuse "$(solstone_msg 407)"
    [ "$dsj_entry" = "${dsj_version}-$(printf '%s' "$dsj_digest" | cut -c1-12)" ] \
        || standalone_refuse "$(solstone_msg 405)"
    [ "$(plain_receipt_value "${dsj_dest}/.release" version 2>/dev/null || true)" = "$dsj_version" ] \
        || standalone_refuse "$(solstone_msg 406)"
    dsj_launcher=$(installed_journal_launcher "$dsj_version" "${dsj_dest}/bin")
    if [ -L "$dsj_launcher" ] || [ ! -f "$dsj_launcher" ] || [ ! -x "$dsj_launcher" ]; then
        standalone_refuse "$(solstone_msg 213)"
    fi
    if [ "$dsj_signature" = verified ]; then
        dsj_output=$(run_installed_journal "${dsj_dest}/bin" "$dsj_version" --version 2>/dev/null || true)
        printf '%s\n' "$dsj_output" | awk -v wanted="$dsj_version" '{ for (i=1; i<=NF; i++) if ($i == wanted) found=1 } END { exit !found }' \
            || standalone_refuse "$(solstone_msg 212)"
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
            report_exit "refusal" "query-malformed" "$(solstone_msg 303 "$ppi_name")"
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
        command -v dpkg-query >/dev/null 2>&1 || report_exit "refusal" "query-unavailable" "$(solstone_msg 144 "dpkg-query")"
        if ppi_out=$(dpkg-query -W -f='${db:Status-Abbrev} ${Version} ${Architecture}\n' "$ppi_name" 2>/dev/null); then
            set -- $ppi_out
            if [ "$#" -ne 3 ]; then
                report_exit "refusal" "query-malformed" "$(solstone_msg 303 "$ppi_name")"
            fi
            case "$1" in
                ii) PPROBE_STATE=INSTALLED ;;
                iU|iF|iW|it) PPROBE_STATE=UNCONFIGURED ;;
                rc) return 0 ;;
                *) report_exit refusal query-malformed "$(solstone_msg 319 "$ppi_name" "dpkg --audit")" ;;
            esac
            PPROBE_VERSION="$2"
            PPROBE_ARCH="$3"
        else
            ppi_status=$?
            [ "$ppi_status" -eq 1 ] || report_exit "refusal" "query-failed" "$(solstone_msg 76 "$ppi_name")"
        fi
        return 0
    fi
    command -v rpm >/dev/null 2>&1 || report_exit "refusal" "query-unavailable" "$(solstone_msg 334 "rpm")"
    if ppi_out=$(rpm -q --qf '%{VERSION}-%{RELEASE} %{ARCH}\n' "$ppi_name" 2>/dev/null); then
        set -- $ppi_out
        [ "$#" -eq 2 ] || report_exit "refusal" "query-malformed" "$(solstone_msg 303 "$ppi_name")"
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
    report_exit refusal "$1" "$(solstone_msg 414 "$2")"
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
            adopt_refuse package-unconfigured "$(solstone_msg 400 "$aip_name" "$aip_audit")"
            ;;
    esac
    [ "$PPROBE_ARCH" = "$aip_arch" ] \
        || adopt_refuse ownership-unknown "$(solstone_msg 398 "$aip_name" "$PPROBE_ARCH" "$aip_arch")"
    if [ "$PPROBE_VERSION" != "$aip_version" ]; then
        if package_candidate_is_older "$PPROBE_VERSION" "$aip_version"; then
            adopt_refuse downgrade-route-unsupported "$(solstone_msg 399 "$aip_name" "$PPROBE_VERSION")"
        fi
        ADOPT_PACKAGE_REPLACE="${ADOPT_PACKAGE_REPLACE}${ADOPT_PACKAGE_REPLACE:+ }${aip_component}"
        return 0
    fi
    aip_root=""
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then aip_root="$SOLSTONE_FAKE_ROOT"; fi
    aip_count=$(cat "${aip_base}/archive_inventory/_is_list" 2>/dev/null || true)
    case "$aip_count" in ''|*[!0123456789]*|0) adopt_refuse ownership-unknown "$(solstone_msg 419 "$aip_name")" ;; esac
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
        adopt_refuse ownership-unknown "$(solstone_msg 420 "$aip_name")"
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
            *) adopt_refuse ownership-unknown "$(solstone_msg 396 "$aip_name" "$aip_path")" ;;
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
        adopt_refuse digest-mismatch "$(solstone_msg 378 "$aip_name")"
    fi
    while IFS= read -r aip_path; do
        if [ -L "${aip_root}${aip_path}" ] || [ ! -f "${aip_root}${aip_path}" ]; then
            adopt_refuse digest-mismatch "$(solstone_msg 156 "$aip_path" "$aip_name")"
        fi
    done < "$aip_listed"
    if ! sha256sum -c --status "$aip_sums" 2>/dev/null; then
        aip_changed=$(sha256sum -c "$aip_sums" 2>/dev/null | awk '/: FAILED/ { sub(/: FAILED.*$/, ""); print; exit }')
        if [ -n "$aip_changed" ]; then
            adopt_refuse digest-mismatch "$(solstone_msg 151 "$aip_changed" "$aip_name")"
        fi
        adopt_refuse digest-mismatch "$(solstone_msg 397 "" "$aip_name")"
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
        report_exit "refusal" "receipt-read-failed" "$(solstone_msg 315)"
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
    [ "$PLS_ROUTE" = "$PKG_VARIANT" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 312 "$pca_component")"
    package_probe_identity "$PLS_NAME"
    if [ "$PPROBE_STATE" = "ABSENT" ]; then
        if [ "$pca_mode" != "removal" ] && [ "$PLS_PHASE" != "intended" ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 314 "$pca_component")"
        fi
        PACKAGE_STATE_PRESENT=0
        return 0
    fi
    PACKAGE_STATE_PRESENT=1
    if [ "$PPROBE_STATE" = UNCONFIGURED ] && [ "$PLS_PHASE" != intended ]; then
        report_exit refusal ownership-unknown "$(solstone_msg 461 "$PLS_NAME" "dpkg --audit")"
    fi
    pca_match=0
    if [ "$PPROBE_VERSION" = "$PLS_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_ARCH" ]; then pca_match=1; fi
    if [ "$PLS_HAS_PRIOR" -eq 1 ] && [ "$PPROBE_VERSION" = "$PLS_PRIOR_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_PRIOR_ARCH" ]; then pca_match=1; fi
    if [ "${PLS_HAS_ADOPT_PRIOR:-0}" -eq 1 ] && [ "$PPROBE_VERSION" = "$PLS_ADOPT_PRIOR_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_ADOPT_PRIOR_ARCH" ]; then pca_match=1; fi
    [ "$pca_match" -eq 1 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 299 "$pca_component")"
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
                rcr_unrecorded="$(solstone_msg 482)"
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
        report_exit refusal ownership-unknown "$(solstone_msg 185 "$rcr_component")"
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
                report_exit "refusal" "receipt-read-failed" "$(solstone_msg 171)"
            fi

            for dus_component in journal cli desktop tmux; do
                dus_count=$(receipt_section_count "$dus_file" "component:${dus_component}")
                case "$dus_count" in
                    0) continue ;;
                    1) ;;
                    *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 170 "$dus_component")" ;;
                esac
                dus_role=$(receipt_value "$dus_file" "component:${dus_component}" role 2>/dev/null) \
                    || report_exit "refusal" "ownership-unknown" "$(solstone_msg 169 "$dus_component")"
                [ "$dus_role" = "$dus_component" ] \
                    || report_exit "refusal" "ownership-unknown" "$(solstone_msg 168 "$dus_component")"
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
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 175)"
            fi
            dus_name=$(cat "${manifest_dir}/components/${dus_component}/arches/${HOST_ARCH}/${PKG_VARIANT}/package_identity/name" 2>/dev/null || true)
            if [ -n "$dus_name" ]; then
                package_probe_identity "$dus_name"
                [ "$PPROBE_STATE" = "ABSENT" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 181 "$dus_name")"
            fi
        done
        report_exit "refusal" "no-selection" "$(solstone_msg 283)"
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
  --no-auto-update     linux: las instalaciones nuevas de diario con ruta predeterminada no activan las actualizaciones automáticas diarias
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
  --no-auto-update     Linux: neue Journal-Installationen auf der Standardroute schalten tägliche automatische Aktualisierungen nicht ein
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
  --no-auto-update     linux: le nuove installazioni del diario sulla via predefinita non attivano gli aggiornamenti automatici giornalieri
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
  --no-auto-update     linux: డిఫాల్ట్ మార్గంలో కొత్త జర్నల్ ఇన్‌స్టాలేషన్‌లు రోజువారీ ఆటోమేటిక్ అప్‌డేట్‌లను ఆన్ చేయవు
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
  --no-auto-update     linux: journal ที่ติดตั้งใหม่ในเส้นทางเริ่มต้นจะไม่เปิดการอัปเดตอัตโนมัติรายวัน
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
  --no-auto-update     Linux: डिफ़ॉल्ट रास्ते से नए जर्नल इंस्टॉल होने पर रोज़ाना के अपने आप होने वाले अपडेट चालू नहीं होते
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
  --no-auto-update     linux : မူလလမ်းကြောင်းဖြင့် ထည့်သွင်းသည့် ဂျာနယ်အသစ်များသည် နေ့စဉ် အလိုအလျောက် အပ်ဒိတ်များကို မဖွင့်ထားပါ။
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
  --no-auto-update     linux：新的默认途径 journal 安装不会打开每日自动更新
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
  --no-auto-update     linux : les nouvelles installations du journal sur la voie par défaut n’activent pas les mises à jour automatiques quotidiennes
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
  --no-auto-update     linux: instalações novas do journal na rota padrão não ativam atualizações automáticas diárias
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
  --no-auto-update     linux: instalasi jurnal baru melalui rute default tidak mengaktifkan pembaruan otomatis harian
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
  --no-auto-update     linux: デフォルトの形式で新しくインストールするジャーナルで、毎日の自動アップデートをオンにしない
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
  --no-auto-update     linux: 기본 방식으로 새로 설치하는 저널에서 매일 자동 업데이트를 켜지 않음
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
  --no-auto-update     linux: new default-route journal installs do not turn on daily automatic updates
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
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --components=|--no-start-components=|--lane=|--version=|--route=|--prefix=|--origin=|--pq-verifier=|--pq-trust=|--pq-offer=|--pq-state-dir=)
                report_exit refusal missing-value "$(solstone_msg 276 "${1%=}" "--help")"
                ;;
            --components|--no-start-components|--lane|--version|--route|--prefix|--origin|--pq-verifier|--pq-trust|--pq-offer|--pq-state-dir)
                if [ "$#" -lt 2 ] || [ -z "$2" ]; then
                    report_exit refusal missing-value "$(solstone_msg 276 "$1" "--help")"
                fi
                case "$2" in -*) report_exit refusal missing-value "$(solstone_msg 276 "$1" "--help")" ;; esac
                ;;
        esac
        case "$1" in
            --components)
                OPT_COMPONENTS="$2"
                shift 2
                ;;
            --components=*)
                OPT_COMPONENTS="${1#*=}"
                [ -n "$OPT_COMPONENTS" ] || report_exit refusal missing-value "$(solstone_msg 275 "--components")"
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
                _sol_unknown=$(solstone_msg 465 "$1"; printf '%s' x)
                report_exit "refusal" "unknown-argument" "${_sol_unknown%x}"
                ;;
        esac
    done
    if [ -n "$OPT_PQ_VERIFIER" ] || [ -n "$OPT_PQ_TRUST" ] || [ -n "$OPT_PQ_OFFER" ] || [ -n "$OPT_PQ_STATE_DIR" ]; then
        if [ -z "$OPT_PQ_VERIFIER" ] || [ -z "$OPT_PQ_TRUST" ] || [ -z "$OPT_PQ_OFFER" ]; then
            report_exit refusal missing-value "$(solstone_msg 276 "--pq-verifier" "--help")"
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
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 457 "$pv_comp")"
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
                report_exit "refusal" "unknown-component" "$(solstone_msg 467 "$ansc_c")"
                ;;
        esac
    done
    [ "$ansc_added" -eq 1 ] || report_exit refusal missing-value "$(solstone_msg 275 "--no-start-components")"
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
    rud_dest="$2"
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
        rud_how="$(solstone_msg 487)"
    fi
    rm -rf -- "$rud_dest"
    report_exit "refusal" "runtime-libraries-missing" "$(solstone_msg 402 "${rud_missing:+: $rud_missing}" "$rud_how")"
}

run_tree_component() {
    manifest_dir="${SCRATCH_DIR}/manifest"
    for rti_component in $SELECTED_COMPONENTS; do
        tree_component_authority "$rti_component" complete
        if [ "$TREE_CLAIM" -eq 0 ] && [ "$TREE_STATE_PRESENT" -eq 1 ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 457 "$rti_component")"
        fi
    done
    receipt_file=$(tree_receipt_path)
    receipt_dir=$(dirname "$receipt_file")
    mkdir -p "$receipt_dir" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 48 "$receipt_dir")"
    if [ -L "$receipt_file" ] || { [ -e "$receipt_file" ] && [ ! -f "$receipt_file" ]; }; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 456 "$receipt_file")"
    fi
    receipt_probe="${receipt_dir}/.install.conf.probe.$$"
    if ! (umask 077 && : > "$receipt_probe") || ! rm -f "$receipt_probe"; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 447 "$receipt_dir")"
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
                    report_exit refusal signature-invalid "$(solstone_msg 418 "https://updates.solstone.app/solstone-journal/install.sh")"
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
                report_exit "refusal" "setup-failed" "$(journal_models_unfinished_message "$(installed_journal_command "$b_component_version" "${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin")" "$(solstone_msg 338 "install.sh")")"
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
                report_exit "refusal" "component-failed" "$(solstone_msg 226)"
            fi
            rm -f "${b_pq_rcpt_snap:-}" 2>/dev/null || true
            if [ "$(plain_receipt_value "$b_native_receipt" signature_verification 2>/dev/null || true)" = skipped ]; then
                report_exit refusal signature-invalid "$(solstone_msg 388)"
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
                if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_HANDLER_ROOT:-}" ]; then
                    h_root="$SOLSTONE_HANDLER_ROOT"
                else
                    h_root="${BUNDLED_RUNTIME}/handlers"
                fi
                handler_bin="${h_root}/${comp}/v1/${comp_entrypoint}"
                [ -f "$handler_bin" ] || tree_mutation_failure "handler-missing" "$(solstone_msg 167 "$comp")"
                chmod 0755 "$handler_bin" || tree_mutation_failure "handler-failed" "$(solstone_msg 58 "$comp")"
                cv_no_start="$OPT_NO_START"
                case "$comp" in desktop) cv_unit=solstone-linux ;; *) cv_unit=solstone-tmux ;; esac
                [ ! -f "${HOME}/.config/systemd/user/${cv_unit}.service" ] || cv_no_start=1
                set -- --prefix "$OPT_PREFIX" --binary "$symlink_target" --route tree --role "$comp"
                [ "$cv_no_start" -eq 0 ] || set -- "$@" --no-start
                [ "$OPT_NO_PATH" -eq 0 ] || set -- "$@" --no-path
                if [ "$cv_no_start" -eq 0 ]; then
                    printf '%s\n' "$symlink_target" > "${SCRATCH_DIR}/handler-rollback/attempted-${comp}" \
                        || tree_mutation_failure "handler-failed" "$(solstone_msg 107 "$comp")"
                fi
                mark_mutation_started
                "$handler_bin" "$@" >&2 \
                    || tree_mutation_failure "handler-failed" "$(solstone_msg 166 "$comp")"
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
            if [ ! -e "$comp_root" ] && [ ! -L "$comp_root" ]; then
                TREE_CREATED_ROOT="$comp_root"
            fi
            if [ "$PQ_ACTIVE" -eq 1 ] && { [ -e "$comp_dest" ] || [ -L "$comp_dest" ]; }; then
                if [ -L "$comp_dest" ]; then
                    report_exit refusal digest-mismatch "$(solstone_msg 115 "$comp")"
                fi
                if [ -L "$comp_current" ] && [ "$(readlink "$comp_current")" = "$comp_current_target" ]; then
                    comp_recheck="${SCRATCH_DIR}/reverify-${comp}.$$"
                    rm -rf -- "$comp_recheck"
                    mkdir -m 0700 "$comp_recheck"
                    tar -xzf "$archive_path" -C "$comp_recheck" \
                        || report_exit refusal archive-extract-failed "$(solstone_msg 54 "$comp")"
                    if ! diff -qr --no-dereference -- "$comp_recheck" "$comp_dest" >/dev/null 2>&1; then
                        report_exit refusal digest-mismatch "$(solstone_msg 115 "$comp")"
                    fi
                else
                    mkdir -p "$comp_root" || report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                    comp_fresh="${comp_root}/.${comp_current_target}.stage.$$"
                    rm -rf -- "$comp_fresh"
                    mkdir -p "$comp_fresh" || report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                    if ! tar -xzf "$archive_path" -C "$comp_fresh"; then
                        rm -rf -- "$comp_fresh" 2>/dev/null || true
                        report_exit "refusal" "archive-extract-failed" "$(solstone_msg 53 "$comp_archive_fn")"
                    fi
                    comp_stale="${comp_root}/.${comp_current_target}.stale.$$"
                    rm -rf -- "$comp_stale" 2>/dev/null || true
                    if ! mv -T "$comp_dest" "$comp_stale"; then
                        rm -rf -- "$comp_fresh" 2>/dev/null || true
                        report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                    fi
                    if ! mv -T "$comp_fresh" "$comp_dest"; then
                        mv -T "$comp_stale" "$comp_dest" 2>/dev/null || true
                        rm -rf -- "$comp_fresh" 2>/dev/null || true
                        report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                    fi
                    rm -rf -- "$comp_stale" 2>/dev/null || true
                fi
            elif [ "$PQ_ACTIVE" -eq 1 ]; then
                mkdir -p "$comp_root" || report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                comp_fresh="${comp_root}/.${comp_current_target}.stage.$$"
                rm -rf -- "$comp_fresh"
                mkdir -p "$comp_fresh" || report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                if ! tar -xzf "$archive_path" -C "$comp_fresh"; then
                    rm -rf -- "$comp_fresh" 2>/dev/null || true
                    report_exit "refusal" "archive-extract-failed" "$(solstone_msg 53 "$comp_archive_fn")"
                fi
                if ! mv -T "$comp_fresh" "$comp_dest"; then
                    rm -rf -- "$comp_fresh" 2>/dev/null || true
                    report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                fi
            elif [ "$(receipt_value "$receipt_file" "component:$comp" verification 2>/dev/null || true)" = "digest-matched; signatures skipped" ] \
                && { [ -e "$comp_dest" ] || [ -L "$comp_dest" ]; }; then
                comp_recheck="${SCRATCH_DIR}/reverify-${comp}"
                mkdir "$comp_recheck"
                tar -xzf "$archive_path" -C "$comp_recheck" \
                    || report_exit refusal archive-extract-failed "$(solstone_msg 54 "$comp")"
                if [ -L "$comp_dest" ] || ! diff -qr --no-dereference -- "$comp_recheck" "$comp_dest" >/dev/null 2>&1; then
                    report_exit refusal digest-mismatch "$(solstone_msg 115 "$comp")"
                fi
            else
                mkdir -p "$comp_dest" || report_exit "refusal" "target-write-failed" "$(solstone_msg 45 "$comp_dest")"
                if ! tar -xzf "$archive_path" -C "$comp_dest"; then
                    report_exit "refusal" "archive-extract-failed" "$(solstone_msg 53 "$comp_archive_fn")"
                fi
            fi

            exec_path="${comp_dest}/bin/${comp_exec_name}"
            [ ! -f "$exec_path" ] && exec_path="${comp_dest}/usr/bin/${comp_exec_name}"
            [ ! -f "$exec_path" ] && exec_path="${comp_dest}/${comp_exec_name}"
            if [ ! -f "$exec_path" ] && [ "$comp" = desktop ]; then
                comp_wrapper=${comp_archive_fn%.tar.gz}
                exec_path="${comp_dest}/${comp_wrapper}/bin/${comp_exec_name}"
            fi
            if [ ! -f "$exec_path" ]; then
                report_exit "refusal" "executable-missing" "$(solstone_msg 147 "$comp_exec_name")"
            fi
            exec_relpath=${exec_path#"${comp_dest}/"}
            if ! app_tree_relpath_valid "$comp" "$comp_version" "$HOST_ARCH" "$comp_exec_name" "$exec_relpath" \
                || ! app_tree_path_unlinked "$comp_dest" "$exec_relpath"; then
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 146 "$comp")"
            fi
            verify_sha256 "$exec_path" "$comp_exec_sha"
            chmod 0755 "$exec_path" || report_exit "refusal" "target-write-failed" "$(solstone_msg 57 "$comp_exec_name")"
            if [ "$comp" = desktop ]; then
                refuse_unloadable_desktop "$exec_path" "$comp_dest"
            fi

            exec_relpath=${exec_path#"${comp_dest}/"}
            if [ -e "$comp_current" ] && [ ! -L "$comp_current" ]; then
                report_exit "refusal" "ownership-conflict" "$(solstone_msg 119 "$comp")"
            fi
            if [ -e "$symlink_target" ] && [ ! -L "$symlink_target" ]; then
                report_exit "refusal" "ownership-conflict" "$(solstone_msg 326 "$symlink_target")"
            fi
            if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_HANDLER_ROOT:-}" ]; then
                h_root="$SOLSTONE_HANDLER_ROOT"
            else
                h_root="${BUNDLED_RUNTIME}/handlers"
            fi
            handler_bin="${h_root}/${comp}/v1/${comp_entrypoint}"
            if [ ! -f "$handler_bin" ]; then
                tree_mutation_failure "handler-missing" "$(solstone_msg 167 "$comp")"
            fi
            chmod 0755 "$handler_bin" || tree_mutation_failure "handler-failed" "$(solstone_msg 58 "$comp")"
            set -- --prefix "$OPT_PREFIX" --binary "$exec_path" --route tree --role "$comp"
            [ "$OPT_NO_START" -eq 0 ] || set -- "$@" --no-start
            [ "$OPT_NO_PATH" -eq 0 ] || set -- "$@" --no-path
            if [ "$OPT_NO_START" -eq 0 ]; then
                printf '%s\n' "$exec_path" > "${SCRATCH_DIR}/handler-rollback/attempted-${comp}" \
                    || tree_mutation_failure "handler-failed" "$(solstone_msg 107 "$comp")"
            fi
            mark_mutation_started
            if ! "$handler_bin" "$@" >&2; then
                tree_mutation_failure "handler-failed" "$(solstone_msg 166 "$comp")"
            fi

            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_BEFORE_CURRENT:-0}" = "1" ]; then
                tree_mutation_failure "test-before-current" "$(solstone_msg 162)"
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
        add_notice "$(solstone_msg 484 "${JOURNAL_PREFIX:-$OPT_PREFIX}")"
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
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 298 "$PC_NAME")"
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
                report_exit refusal ownership-unknown "$(solstone_msg 460 "$PC_NAME")"
            fi
            PC_PUBLISH_INTENDED=0
            package_fetch_install
            package_publish_phase "$PC_ROLE" payload payload
            package_complete_after_payload
            continue
        fi
        [ "$PQUERY_STATE" = "INSTALLED" ] || report_exit "refusal" "query-malformed" "$(solstone_msg 308)"
        if [ "$PQUERY_ARCH" != "$PC_ARCH" ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 182 "$PC_NAME" "$PQUERY_ARCH")"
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
            add_notice "$(solstone_msg 401 "$PC_NAME")"
            continue
        fi
        if [ "$PFO_COUNT" -ne 1 ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 177 "$PC_NAME")"
        fi

        if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } \
            && { [ "$PFO_MATCH" = "target" ] || [ "$PFO_MATCH" = "both" ]; } && [ "$PFO_ROLE" != "$PC_ROLE" ]; then
            report_exit "refusal" "role-conflict" "$(solstone_msg 176 "$PFO_ROLE")"
        fi
        if [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ] || [ "$PC_ROLE" = "desktop" ]; then
            if package_candidate_is_older "$PQUERY_VERSION" "$PC_VERSION"; then
                report_exit "refusal" "downgrade-refused" "$(solstone_msg 184 "$PC_NAME" "$PQUERY_VERSION" "$PC_VERSION")"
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
                                    report_exit "refusal" "role-conflict" "$(solstone_msg 176 "$PFO_PRIOR_ROLE")"
                                fi
                                package_set_prior_from_owner_prior
                            elif [ "${PFO_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
                                if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_ADOPT_PRIOR_ROLE" != "$PC_ROLE" ]; then
                                    report_exit "refusal" "role-conflict" "$(solstone_msg 176 "$PFO_ADOPT_PRIOR_ROLE")"
                                fi
                                package_set_adopt_prior_from_owner
                            fi
                            PC_PUBLISH_INTENDED=0
                            package_fetch_install
                            package_publish_phase "$PC_ROLE" payload payload
                            package_complete_after_payload
                            ;;
                        *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 178 "$PC_NAME")" ;;
                    esac
                elif { [ "$PFO_MATCH" = "prior" ] || [ "$PFO_MATCH" = "both" ]; } && [ "$PFO_HAS_PRIOR" -eq 1 ]; then
                    if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_PRIOR_ROLE" != "$PC_ROLE" ]; then
                        report_exit "refusal" "role-conflict" "$(solstone_msg 176 "$PFO_PRIOR_ROLE")"
                    fi
                    package_set_prior_from_owner_prior
                    PC_PUBLISH_INTENDED=1
                    package_fetch_install
                    package_publish_phase "$PC_ROLE" payload payload
                    package_complete_after_payload
                elif { [ "$PFO_MATCH" = "prior" ] || [ "$PFO_MATCH" = "both" ]; } && [ "${PFO_HAS_ADOPT_PRIOR:-0}" -eq 1 ]; then
                    if { [ "$PC_ROLE" = "journal" ] || [ "$PC_ROLE" = "cli" ]; } && [ "$PFO_ADOPT_PRIOR_ROLE" != "$PC_ROLE" ]; then
                        report_exit "refusal" "role-conflict" "$(solstone_msg 176 "$PFO_ADOPT_PRIOR_ROLE")"
                    fi
                    package_set_adopt_prior_from_owner
                    PC_PUBLISH_INTENDED=1
                    package_fetch_install
                    package_publish_phase "$PC_ROLE" payload payload
                    package_complete_after_payload
                else
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 178 "$PC_NAME")"
                fi
                ;;
            payload)
                if package_owner_matches_target && { [ "$PFO_MATCH" = "target" ] || [ "$PFO_MATCH" = "both" ]; }; then
                    package_complete_after_payload
                else
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 179 "$PC_NAME")"
                fi
                ;;
            *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 180 "$PC_NAME")" ;;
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
            report_exit "refusal" "receipt-write-failed" "$(solstone_msg 368)"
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
        [ "$TREE_STATE_PRESENT" -eq 0 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 458 "$utc_component")"
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${utc_component}"
        return 0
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
    case "$utc_component" in
        journal)
            utc_journal=$(installed_journal_launcher "$TREE_JOURNAL_VERSION" "${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin")
            if [ -x "$utc_journal" ] && ! run_installed_journal "${utc_journal%/*}" "$TREE_JOURNAL_VERSION" setup --clean-uninstall --yes --installer-transaction >&2; then
                report_exit "refusal" "handler-failed" "$(solstone_msg 219)"
            fi
            ;;
        desktop|tmux)
            utc_receipt=$(tree_receipt_path)
            utc_target=$(receipt_value "$utc_receipt" "component:${utc_component}" current_target)
            utc_rel=$(receipt_value "$utc_receipt" "component:${utc_component}" executable_relpath)
            utc_binary="${OPT_PREFIX}/opt/solstone/${utc_component}/${utc_target}/${utc_rel}"
            [ -x "$utc_binary" ] \
                || report_exit "refusal" "handler-missing" "$(solstone_msg 346 "$utc_component")"
            utc_handler="${utc_handlers}/${utc_component}/v1/uninstall-${utc_component}-service"
            if [ -f "$utc_handler" ]; then
                chmod 0755 "$utc_handler" || report_exit "refusal" "handler-failed" "$(solstone_msg 59 "$utc_component")"
                "$utc_handler" --prefix "$OPT_PREFIX" --binary "$utc_binary" --route tree --role "$utc_component" >&2 \
                    || report_exit "refusal" "handler-failed" "$(solstone_msg 463 "$utc_component")"
            elif [ "$utc_component" = "tmux" ]; then
                "$utc_binary" uninstall-service >&2 \
                    || report_exit "refusal" "handler-failed" "$(solstone_msg 350 "$utc_component")"
            else
                report_exit "refusal" "handler-missing" "$(solstone_msg 464 "$utc_component")"
            fi
            ;;
    esac
    case "$utc_component" in
        journal|cli)
            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_TREE_UNINSTALL_AFTER_PUBLIC:-}" = "$utc_component" ]; then
                report_exit "refusal" "remove-failed" "$(solstone_msg 163)"
            fi
            rm -f "${JOURNAL_PREFIX:-$OPT_PREFIX}/current" "${JOURNAL_PREFIX:-$OPT_PREFIX}/install-receipt" \
                || report_exit "refusal" "remove-failed" "$(solstone_msg 88)"
            rm -rf "${JOURNAL_PREFIX:-$OPT_PREFIX}/versions" || report_exit "refusal" "remove-failed" "$(solstone_msg 89)"
            remove_journal_path_blocks "${JOURNAL_PREFIX:-$OPT_PREFIX}" \
                || report_exit "refusal" "remove-failed" "$(solstone_msg 92 "PATH")"
            ;;
        desktop|tmux)
            utc_receipt=$(tree_receipt_path)
            utc_public=$(receipt_value "$utc_receipt" "component:${utc_component}" public_path)
            utc_current=$(receipt_value "$utc_receipt" "component:${utc_component}" current)
            utc_root="${OPT_PREFIX}/opt/solstone/${utc_component}"
            rm -f "$utc_public" || report_exit "refusal" "remove-failed" "$(solstone_msg 94 "$utc_component")"
            if [ "$TEST_SEAM" -eq 1 ] && [ "${SOLSTONE_TEST_FAIL_TREE_UNINSTALL_AFTER_PUBLIC:-}" = "$utc_component" ]; then
                report_exit "refusal" "remove-failed" "$(solstone_msg 163)"
            fi
            rm -f "$utc_current" || report_exit "refusal" "remove-failed" "$(solstone_msg 91 "$utc_component")"
            rm -rf -- "${utc_root:?}" || report_exit "refusal" "remove-failed" "$(solstone_msg 93 "$utc_component")"
            ;;
    esac
    publish_tree_uninstall_receipt "$utc_component"
    REMOVED_COMPONENTS="${REMOVED_COMPONENTS}${REMOVED_COMPONENTS:+ }${utc_component}"
    SUCCEEDED_COMPONENTS="${SUCCEEDED_COMPONENTS}${SUCCEEDED_COMPONENTS:+ }${utc_component}"
}

uninstall_package_component() {
    upc_component="$1"
    ATTEMPTED_COMPONENTS="${ATTEMPTED_COMPONENTS}${ATTEMPTED_COMPONENTS:+ }${upc_component}"
    package_component_authority "$upc_component" removal
    if [ "$PACKAGE_CLAIM" -eq 0 ]; then
        [ "$PACKAGE_STATE_PRESENT" -eq 0 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 318 "$upc_component")"
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${upc_component}"
        return 0
    fi
    package_load_section "$PACKAGE_RECEIPT_FILE" "$upc_component" \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 313 "$upc_component")"
    upc_name="$PLS_NAME"
    package_query_current "$upc_name"
    if [ "$PQUERY_STATE" != "ABSENT" ]; then
        mark_mutation_started
        if [ "$upc_component" = "journal" ]; then
            if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then upc_bin="${SOLSTONE_FAKE_ROOT}/usr/bin"; else upc_bin=/usr/bin; fi
            upc_journal=$(installed_journal_launcher "$PQUERY_VERSION" "$upc_bin")
            [ ! -x "$upc_journal" ] || run_installed_journal "${upc_journal%/*}" "$PQUERY_VERSION" setup --clean-uninstall --yes --installer-transaction >&2 \
                || report_exit "refusal" "handler-failed" "$(solstone_msg 219)"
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
        { [ "$PQUERY_STATE" = "ABSENT" ] || [ "$PQUERY_STATE" = "CONFIG_FILES" ]; } || report_exit "refusal" "package-remove-failed" "$(solstone_msg 316 "$upc_name")"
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
        MOVE_ROOT_MESSAGE="$(solstone_msg 360)"
        move_say "$(solstone_msg 360)"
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
        MOVE_ROOT_MESSAGE="$(solstone_msg 361)"
        move_say "$(solstone_msg 361)"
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
                printf '\n%s\n' "$(solstone_msg 416)"
            else
                printf '\n%s\n' "$(solstone_msg 417)"
            fi
            if ! desktop_config_exists; then
                printf '%s\n' "$(solstone_msg 288)"
            fi
            printf '%s' "$(solstone_msg 271 "yes" "no")"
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
        MOVE_ROOT_MESSAGE="$(solstone_msg 357)"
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
                printf '%s\n' "$(SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 339 "yes" "no")" > /dev/tty
            else
                printf '%s\n' "$(solstone_msg 339 "yes" "no")" >&2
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
        report_exit "refusal" "pin-mismatch" "$(solstone_msg 273 "verifier_id" "$rtm_verifier" "minisign" "${DESKTOP_KEY_ID}")"
    fi
    [ "$DESKTOP_PREFLIGHT_DONE" -eq 1 ] || preflight_desktop_authority
    if [ "$check_var" != "tree" ] && [ "$TEST_SEAM" -eq 0 ]; then
        for package_tool in $(package_route_tools); do
            command -v "$package_tool" >/dev/null 2>&1 || report_exit refusal missing-package-tool "$(solstone_msg 317 "$package_tool")"
        done
    fi

    if ! create_tmux_marker; then
        move_say "$(solstone_msg 362 "$HOME" "/.local/share/solstone-linux/desktop-capture-off")"
        MOVE_ROOT_CODE="move-not-started"
        MOVE_ROOT_MESSAGE="$(solstone_msg 359)"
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
                MOVE_ROOT_MESSAGE="$(solstone_msg 358)"
                rtm_line="curl -fsSL https://solstone.app/install.sh | sh -s -- --uninstall --components tmux --lane $(shell_quote "$OPT_LANE")"
                [ "$TMUX_OLD_ROUTE" != "tree" ] || rtm_line="${rtm_line} --prefix $(shell_quote "$TMUX_OLD_PREFIX")"
                move_say "$rtm_line"
            fi
            ;;
        75)
            TMUX_MOVE_REASON="retry"
            MOVE_ROOT_MESSAGE="$(solstone_msg 356)"
            ;;
        *)
            TMUX_MOVE_STATUS="failed"
            TMUX_MOVE_REASON="failed"
            MOVE_ROOT_MESSAGE="$(solstone_msg 355)"
            rtm_last=$(awk 'NF { line = $0 } END { print line }' "$rtm_err" 2>/dev/null || true)
            if [ -n "$rtm_last" ]; then
                move_say "$(solstone_msg 403 "$rtm_last")"
            else
                move_say "$(solstone_msg 404 "$rtm_code")"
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
    report_exit "success" "uninstalled" "$(solstone_msg 347)"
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
        de|it|te|th|hi|my|fr|id|ja|ko) printf '%s\n' "$_sol_tag"; return ;;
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
installer-desktop-selected-filename-does-not-match-its
installer-desktop-selected-route-is-invalid
installer-desktop-solstone-desktop-role-desktop-version
installer-desktop-source-commit-is-invalid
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
an existing journal installation uses the low-level journal bootstrap; update it with 1 21 2, and 3. Nothing was changed. To fix: 4, then run the installer again.Another platform installation holds the tree lock at 11 appeared during installation; nothing was replacedArchitecture 1 is not supported by Solstone platformAvailable mac components: journal app, solstone appBootstrap contract version 1 is unsupported (requires >= 2)Bootstrap revision 1 is unsupported (requires >= 2)1 cannot be combined with 2 or 31 cannot contain control charactersCannot install both journal and cli simultaneously (source ambiguous)choose what to install with 1 2, 3, 4, 5, or 6. for example: 7choose what to install with 1 2, 3, 4, or 5. for example: 6choose 1 or 2Component 1 is claimed by both tree and package routesComponent 1 is not installed; upgrade installs nothing newComponent 1 is package-ownedComponent 1 is tree-owned1 contains unsupported shell or path syntaxCould not atomically publish current pointer for 1Could not atomically publish public pointer for 1Could not atomically publish the tree install receiptCould not create a protected staging directory in 1Could not create component destination 1Could not create public binary directory 1Could not create the installer workspaceCould not create tree receipt directory 1Could not detach the verified 1 disk imageCould not discard empty tree uninstall receiptCould not download and verify 1. Check your connection or 2, then retry.could not download from 1; check any error above and try againCould not extract 1 into its content-addressed destinationCould not extract the verified 1 archive.Could not install 1 in 2Could not keep a copy of the install receipt before taking over the journal. Nothing was changed.Could not make 1 executableCould not make the 1 install handler executableCould not make the 1 uninstall handler executableCould not mount the downloaded 1 disk imageCould not prepare a mount point for 1could not prepare installer runtimeCould not preserve package receipt sectioncould not preserve package receipt section for 1Could not preserve package receipt section for 1Could not preserve the 1 receipt sectionCould not preserve the unchanged 1 receipt sectionCould not protect the installer workspaceCould not publish package receiptCould not publish package uninstall receiptcould not publish refreshed package receiptCould not publish the package receipt headerCould not publish the tree receipt headerCould not publish tree uninstall receiptCould not query package 1Could not query package identity for 1Could not read 1Could not read package identity for 1Could not read package receiptCould not read the files the 1 package installed.Could not record absent pointer 1Could not record existing path 1Could not record existing pointer 1could not record 1 stateCould not record the pending journal installCould not remove completed tree receipt1; could not remove incomplete payload at 2Could not remove journal ownership pointersCould not remove journal payload versionscould not remove package 1; check any output aboveCould not remove the 1 current pointerCould not remove the journal's 1 lines from your shell startup filesCould not remove the 1 payloadCould not remove the 1 public pointerCould not retain package receipt statecould not retain package receipt stateCould not stage current pointer for 1could not stage handler rollback stateCould not stage 1 in 2could not stage installer runtimeCould not stage package component receiptCould not stage package receiptCould not stage package receipt readCould not stage pointer rollback stateCould not stage public pointer for 1could not stage refreshed package receiptcould not stage service rollback for 1could not stage service rollback stateCould not stage the package receipt headerCould not stage the pending journal receiptCould not stage the 1 receipt sectionCould not stage the tree install receiptCould not stage the tree receipt headerCould not stage tree uninstall receiptCould not verify the installed 1 files against the signed release. Install a newer release.could not write installer runtimeCryptographic verification failed for 11 is required to install the mac appsCurrent path for 1 exists but is not a platform-managed symlinkCurrent pointer for 1 does not match its receiptDesktop artifact digest is invalidDesktop artifact member is missing 1Desktop artifacts array is invalidDesktop Cargo.lock digest is invalidDesktop native artifact does not match the selected platform entryDesktop native identity does not match the selected platform entrydesktop native manifestDesktop native manifest contains duplicate selected artifactsDesktop native manifest is invalid (1)Desktop native manifest is missing 1Desktop native manifest is missing the selected artifactDesktop native manifest 1 is unsupporteddesktop native signatureDesktop selected filename does not match its producer routeDesktop selected route is invalid  - desktop: Solstone Desktop (role: desktop, version: 1)
Desktop source commit is invalid1 disk imagesolstone only updates forward (1 is older than 2). nothing was changed. if you passed 3, run the installer again without it to install the latest release.downloaddownload of 1 failed; check any error above and try againdownloading 11 is required to compare Debian package versions1 is required to detect package ownershipExecutable for 1 does not match its receiptExecutable for 1 is not ownedExecutable 1 not found in unpacked treeExpected an application bundle at 1Failed to download 1Fake package root is required for journal setup1 from the 2 package does not match the signed release.finish setup: 1 2finish setup: 12finish setup in the browser that just opened. if you close it, run: 1 2from another computer, forward the journal's ports over 1:1 from the 2 package is missing or is not a regular file.could not install package 1; check any output above1 scheme is only permitted for loopback hosts: 21 status 2 from 31 status 2 while downloading 31 host not approved: 2Injected failure before current pointer publicationInjected tree uninstall interruptioninstall complete.install directory: 1Install handler failed for 1Install handler is missing for 1Install receipt for 1 has the wrong roleInstall receipt for 1 is malformedInstall receipt has duplicate ownership for 1Install receipt is not a readable regular fileinstallation interrupted; no existing app was replacedinstallation interrupted; preserve installed files and receipts before retryinginstallation was interruptedInstalled files exist without an ownership receiptInstalled journal package is owned by role 1Installed package 1 does not have a unique package receiptInstalled package 1 does not match intended receiptInstalled package 1 does not match payload receiptInstalled package 1 has an invalid receipt phaseInstalled package 1 has no ownership receiptInstalled package 1 has unexpected architecture 2Installed package identity did not match candidate 1Installed package 1 version 2 is newer than candidate 3installed state for 1 has no platform receipt; preserve the installed files; platform ownership cannot be establishedthe installed 1 update verifier could not be confirmed for this updateInvalid component selection '1'Invalid component selection '1' (to skip the menu, run: 2; choices: 3)Invalid installer origin: 1Invalid loopback origin: 1Invalid platform version: 1Invalid release lane: 11 is already installed; updates stay inside the app.1 is not an available applications directory'1' is not one of the choices.
1 is not writable; download the app and move it there with 2it is needed so that two installs cannot run at onceit is needed to check each downloadit is needed to unpack each downloadit was not installed from 1its current pointer is unreadableits current pointer leaves its own treeits install receipt does not record signature verificationits install receipt has an unsupported schemaits install receipt has no single 1its install receipt is not a readable fileits install receipt is not for a tree installits install receipt is too largeits install receipt records an invalid versionits install receipt records an unsupported role or setup stateits install receipt records no release laneits journal command does not report the version in its install receiptits journal command is missingits version directory or current pointer is missingjournal checksum sidecarJournal checksum sidecar does not match the selected platform entryJournal checksum sidecar is invalid (1)Journal checksum sidecar is missing required file 1journal clean uninstall failedjournal command does not match its owned treejournal current pointer is not ownedjournal current pointer is unreadablejournal current pointer leaves its owned treejournal current target is missingjournal install receipt does not match installed statejournal installation did not finish; see its output abovejournal launcher does not match installed statejournal launcher version does not match its receiptJournal minimum bootstrap revision is invalidJournal native file map does not match the selected platform entryJournal native identity does not match the selected platform entryjournal native manifestJournal native manifest is invalid (1)Journal native manifest is missing 1Journal native manifest is missing required file 1journal native signaturejournal payload contains an unsupported symbolic linkJournal release commit is invalidJournal release field 1 does not match the selected platform entryJournal release identity does not match the selected platform entryJournal release lock digest is invalidjournal release metadataJournal release metadata is invalid (1)Journal selected filename does not match its producer routeJournal selected route is invalidJournal setup did not finish; see its output above. Once the problem is fixed, run the same 1 command again. If model installation did not finish, run 2 3 first.  - journal: Solstone Journal (role: journal/cli, version: 1)
Latest platform version is invalidLatest version response is malformedmacos did not accept the downloaded 1macos did not accept the downloaded 1 disk imagemacos did not accept the installed 1macos version could not be determinedmacos version 1 is not supportedmanifest catalogue coordinate does not match the requested coordinatemanifest 1 exceeds maximum digitsmanifest 1 is invalidManifest contains duplicate keys (1)Manifest is missing required field 1Manifest lane does not match the requested laneManifest lane is invalidManifest minimum installer revision is invalidManifest platform key ID does not match the embedded pinManifest platform key ID is invalidmanifest platform version does not match the requested coordinatemanifest platform version is invalidmanifest protocol version must be 1Manifest rejected by RFC 8785 schema whitelist parser (1)Manifest requires minimum installer revision 1 (current installer is revision 2)1 became unavailable during verification. Run the installer again.move solstone for tmux into the solstone app? answer 1 or 2: Multi-hop redirect or non-200 code (1) from 2Native authority 1 '2' does not match expected pin '3:4' for component desktopNative authority 1 '2' does not match expected pin '3' for component 41 needs a value1 needs a value; see 21 needs an absolute directory1 2 needs 3, which was not found. Nothing was changed. To fix: leave out 4, and the installer uses its default tree route.Neithernext: open solstone from your app menu. its journal tab finds a journal on this computer, or takes a pairing link from one on another computer.No component selection was madeNo component selection was made (to skip the menu, run: 1; choices: 2)No installed components were detected for upgrade1 2 nor 31. Nothing in your journal was removed. 2 the same 3 command again, and it will finish installing the journal.Notice: 1Notice: 1 was installed, but its disk image remains mounted.on this computer the solstone app won't take in your screen, audio or desktop activity until you turn them on in the app.Once the problem above is fixed, runonce the problem above is fixed, runone of them is needed to download solstoneOperating system 1 is not supported by Solstoneor open solstone from your app menu: its journal tab finds your journal, and one press connects.Origin is not approved: 1package command needs approval before it can runpackage command plan was not usablepackage command was not approvedPackage database does not confirm payload receipt for 1Package database identity for 1 does not match its receiptPackage helper failed to plan package 1Package helper PING failedPackage helper script not found at 1Package identity for 1 is malformedpackage operations need 1 access; run 2, then retry, or use the tree routepackage operations need 1; install it or use the tree routePackage-owned journal launcher is unavailablepackage-owned launcher 1 is unavailablePackage query returned an unsupported statePackage query returned malformed absencePackage query returned malformed identityPackage query returned malformed outputPackage receipt for 1 does not match this host routePackage receipt for 1 is malformedPackage receipt for 1 is not confirmed by the package databasePackage receipt is not a readable regular filePackage 1 remains installedpackage route requires 1; install it or use the tree routePackage state for 1 has no ownership receiptpackage state for 1 needs inspection with 2Payload directory for 1 is not ownedplatform catalogueplatform signaturepreview complete; no changes made.preview complete; no changes madeProduction installer origin must be 1Public path 1 exists but is not a platform-managed symlinkPublic pointer for 1 does not match its receipt1; recovery is incomplete; preserve the payload and receipts for inspectionRedirect response missing Location header from 1Redirect scheme or authority change forbiddenreplace 1 and 2 with this computer's 3 login and address, and keep that terminal open. the second port lets an agent on this computer finish connecting from your other computer's browser.replace 1 and 2 with this computer's 3 login and address. keep that terminal open, then open 45 on the other computer. the second port lets an agent on this computer finish connecting from that browser.1 response exceeds 2 bytes1 is required to detect package ownershipRunrunrun the installer as the person who will use solstone, or pass 1 and set up services as that personrun the same 1 command again.run this package command? answer 1 or 2schema 1 manifest must not contain 1schema 2 manifest missing 1schema 2 manifest version must equal components.journal.versionSelect 1-3, or press 1 for the journal app only: Select components by number (1-3), or press 1 for the journal only: Select components by number (1-4), or press 1 for the journal only: selected binary is unavailable for 1 service removalSelected components uninstalled successfullySelected mac apps installed successfully. Open them to finish setup and receive updates.1 service operation failed; see diagnostics aboveService removal failed for 1service setup/start was skipped (1).1 mismatch for 2 (expected 3, got 4)
solstone for linux:

solstone for mac:
solstone for tmux could not be moved into the solstone app; it was left in placesolstone for tmux has not been moved yet; run the upgrade again latersolstone for tmux was kept; the move was not approvedsolstone for tmux was moved into the solstone app, but the old install could not be removedsolstone for tmux was not moved: a setting it needs could not be savedsolstone for tmux was not moved into the solstone app. to move it, run this installer as yourself, not as root.solstone for tmux was not moved into the solstone app: the move is not available on this computer yet.solstone for tmux was not moved into the solstone app: could not create 12solstone on macos requires Apple SiliconSolstone Platform Catalogue:
solstone requires macos 15 or later1 authentication failedterminal is part of the solstone app; choose desktoptest seam forced package global refresh failureThat option applies only to linux installsthe browser could not open. open the setup link above.the browser could not open. run the command above.the desktop app isn't available for 1The downloaded 1 has an invalid code signatureThe downloaded 1 has the wrong bundle identifierThe downloaded 1 has the wrong signing teamThe downloaded 1 signing identity could not be readThe downloaded 1 disk image has an invalid signatureThe files the 1 package installed are not the files of the signed release.The installed 1 has an invalid code signatureThe installed 1 has the wrong bundle identifierThe installed 1 has the wrong signing teamThe installed 1 signing identity could not be readthe journal in 1 could not be identified, so this installer did not take it over: 2. Nothing was changed. For help, see 3the journal in 1 follows the 2 lane. To keep it there, run the same command again with 3 4. Nothing was changed.the journal in 1 is installed as 2. To update it, run the same command again with 3 4. Nothing was changed.the journal in 1 was installed by the journal's own installer. To remove it with this installer, run this installer with 2 first, which takes the journal over where it is, then remove it. Nothing was changed.1; the journal installed and is ready to use, but this installer could not record that it did. Once the problem above is fixed, run the same 2 command again to record it.The Journal installer did not verify the existing files.The journal is installed, but its model installation did not finish. Nothing in your journal was removed. To finish it, run: 1 2, then 31. The journal was not installed, so 2 the same 3 command again.The mac app installer does not remove appsThe mac app installer uses the current release channelThe mac apps update themselves; open each app to update itThe mac download redirect is malformedThe mac download redirected outside its approved release channelThe package database lists something other than a file for the 1 package: 2.1the 2 package does not match the signed release.The 1 package on this computer is for 2, and this release is for 3.The 1 package on this computer, 2, is newer than this release.The 1 package on this computer is not fully installed. Check it with 2 first.the 1 package on this computer now updates with this installer.the solstone app can't start on this computer yet, because it needs libraries that aren't installed1. install them with 2 and then run the same command again.the solstone app could not take over solstone for tmux: 1the solstone app could not take over solstone for tmux (exit 1)the version it selects does not match its install receiptthe version it selects does not match its release recordthe version it selects has an invalid digest recordthe version it selects has no 1 recordthe version it selects is not a real directorythen open solstone from your app menu: its journal tab finds your journal, and one press connects.then run 1 2 on this computer to print a link. open that link on the other computer within a minute.this computer has a second journal installation in 1, from the journal's own installer, so this installer will not change either one. Nothing was changed. For help, see 21; this installer could not put back its install receipt at 21 This installer did not take it over. Nothing was changed.1. This installer did not take over your journal, and it works as it did before, in 2. 3 the same 4 command to try again.this installs the solstone app, moves solstone for tmux into it, and removes solstone for tmux. what it still has waiting goes into your journal through the solstone app, and anything that can't go stays on this computer.this moves solstone for tmux into the solstone app, and removes solstone for tmux. what it still has waiting goes into your journal through the solstone app, and anything that can't go stays on this computer. if the solstone app isn't paired yet, it pairs with the journal solstone for tmux uses.This release cannot verify the installed journal program. To verify the current installation, use the journal installer from 1 with the installed prefix, role, and journal version from its install receipt.This release has no file inventory for the 1 package.This release's file inventory for the 1 package is not usable.Tmux artifact digest is invalidTmux artifact member is missing 1Tmux artifacts array is invalidtmux checksum manifestTmux checksum manifest is invalid (1)Tmux checksum manifest is missing 1tmux checksum signatureTmux executable digest is invalidTmux executable identity does not match the selected platform entryTmux native identity does not match the selected platform entryTmux selected artifact digest does not match signed checksumsTmux selected filename does not match its producer routeTmux selected route is invalid  - tmux: Solstone Tmux Integration (role: tmux, version: 1)
Tmux source commit is invalidTmux target artifact does not match the selected platform entrytmux target manifestTmux target manifest contains duplicate selected artifactsTmux target manifest digest does not match signed checksumsTmux target manifest is invalid (1)Tmux target manifest is missing 1Tmux target manifest is missing the selected artifactTmux target 1 is unsupportedto add the solstone app on this computer, run:to finish setup, open your journal's address with 1 at the end, usually 2.to get updates through your system's updater, add the solstone repository: 1Tree receipt directory 1 is not writableTree receipt for 1 contains an unsafe executable pathTree receipt for 1 contains an unsafe targetTree receipt for 1 does not match installed statetree receipt for 1 has invalid service policyTree receipt for 1 is incompletetree receipt for 1 is missing service policyTree receipt for 1 leaves its owned pathsTree receipt path is not a readable regular fileTree receipt path 1 is not a regular fileTree state for 1 changed before installationTree state for 1 has no ownership receiptTree state for 1 is incompleteunconfigured package 1 does not match the pending installationunconfigured package 1 has no matching pending installation; inspect 2uninstall complete.Uninstall handler failed for 1Uninstall handler is missing for 1Unknown argument: 1Unknown route: 1Unrecognized component: 1Unrecognized mac component: 1Unsupported architecture for Desktop: 1Unsupported architecture for Tmux: 1unsupported 1: 2Unsupported URL scheme: 1upgrade complete.URL contains forbidden fragment: 1URL contains forbidden userinfo: 1to use the apps in this shell: 1Variant 1 for 2 on 3 is missing in manifestVerify the Journal installation before removing it.was foundwas not found1 was not moved into placewithout this installer's record, so this installer will not change it. Nothing was changed.your journal and the solstone app update themselves: once a day they check for a new version and install it in the background. your journal never restarts on its own; the new version starts the next time it does. to turn this off: 1your journal now updates with this installer, from where it is: 1your journal updates itself: once a day it checks for a new version and installs it in the background. the new version starts the next time your journal does. to turn this off: 11. Your journal was updated where it is, in 2, but this installer did not take it over. Once the problem above is fixed, run the same 3 command again.your package manager
SOLSTONE_PACK_en_US
}
_sol_load_es_419() {
    _sol_pack_load <<'SOLSTONE_PACK_es_419'
de el la El ar o 0no d 1se que xa d1!e un ^Llen conal La  0H es os Cr6Llci~m ó 2senta 2esta 0wQ41su 071 8o Cdesuna 42C,Malizlo do 2ta adatu las :o P~3lNprom696orpor f0recibapptmux:oper: 8fR5istrOlFUZma #5Ue enlace ado a 1TSt6BGVreNere comwdR0L+ er 6or = s 0 Co.4@.o.18G1PbQuNuquiZe #eadXbleárbol liciniciZenativwl^9cambiOo N0que,Etraw~%<o60U@ada a:prabre YZ^-oAl H,#o 1ATc9Aa5gWionOlaparariverpaquetman6Mciontiene sS+ble ;o >YmXcaQ0K2QNtartefNONdWincoXte 6oLnS1jaw, da sin sta 2Yes-Wa 5o L1, -o t >o%<a6RBa9puifiactarchiva 5%Kcargminter3xWcSnade72>o directori!eto tenárbolincorrectoD7(d)a 75Y%E71d; B8revisarribaa, a uW~Ueal, . Cfirmexistas veza. a a !esB1fir=fir;>OeslaHIb8hn3hashDantE4^Jimahdisco ón No adorponplapretoriregruntZfiguWe . 6<Para 08M0solo T<WUint58fYS2PSQ0le9luego serviciv3aeIectmac WXG27a,gelige canIesc=ca o-aenHtra ECed. si 3:Ga% y PO6,, PUZhY/41+;47jr 1CNilk: lZB09ja , ReTA-a anTiorYa ErX3m7%válilhdiy#MWválidWáescri4Ltafalnciónb=idUOBco#luelve a ;50idad6d/WQV-advincu6LedirecJ5hay Edn. f%dindiHserv!MPónDbJ6V8@0c.) Fhace _Bmacos otrcarlaa G1A2^9;didaWad5a 01!CA2fHTece 7m7d. u7H3/G8F:3gGmFsDnYDy 2Vz+M>Krol R5u~fallLgs3xuObvpi~zS0CU:5>VZgdiv3wtodavo1, b1Falnmo9Nres1GHdeja pArmavzo yreci#a 0^qFcreZsigue naveg0segunllanz0 código kXinstálareem2zfktop3i7t9corrij^vR;pinstazsiejec6aeleczM51VsH8raQpia pletUrQL7le _dis1iHsulg2arloeron genK6pu5Z, @FpubTDX/Qía arranC/2bN7anlkAxhiIUfMbmás salida #ej=nuevéCo BinjCD7R^j, o K7L9ysistK%6N6XFOerfor=3servUUM20revisi~F d9@4menúmero adSistraprobhsecQCkareguvalorsumaCGURL áloén ste o 8inTrua B1g1SresCqué 1e6,C:513puer767Yyo O2Uo 3r#NLm, oLR. CuPonGdca~LicampFUYOAI: mFex: w%DorigGJ4+Ea#oo. Nn>8ov>fOl3vi,: 8gOnQO-du2T0escribi.L_IGTwvhibidB,cR_1cS:~abrizacuUH8rWin0Vus^Af0ó. aosBE4b  - 2Q4p  1) 3q_5~@ealshelIxmomoz   3R_biy KDk6lpin 7^cRFall4ly dupT3.5QQo SDhtaQ5s2DDx@Fmop+esWUviSOn8D WJrN-J0nJ0_deterSpri9au4dad/7~255BA=BadoDl4nE;0Va 1rG7HocidE3PMNivF1CJF-r3VSb0Mc=lra debe s9_o 9respuWXjournalpendi@sKt40FCom1Elige apunnma=Phostmíni=púbTark<, coordenjx103nombre 0a35mit^Le0fpu%2HuFhac9GO(rol: _simbóTo incluye usVhemO!18>sXhvductora0publiT6aceptL:pulsiFob6ayuda, aron correctamt2pestaña OencuUrUor60LQCy, L: d)
400atómic^y ZAl4Edispositiv+cre4aq~.solstoncoinci2taforPput05pati_VMYZWmismo necesiformacfLdigencabez@ectufuerXlegiRasí Asu;G0_0AladevolviSba90datbaauxiliItolkQ(oQH)
ItolkQ(oQH, +)
IlOy 8
  2Rs,
  2R1,
Q>H
Q8
Q.(L20uLo 8H)
  4R+
94EuU+ay-7CSk-!Ego RGCf;BQútalo vLz:qmfJlo.-!Ego RGCjBQútalo L5klugar.-Gi-G.C04o j4e9,yttambiIEDOX3aHm8RYHbYHbJm1_mWmenbESucYTodN;2ZTcdSE>Dvacío i
gYjO960bajo niv1i; Malíza2Li0y tA!resolzlo, DCIj: FALuego Ry.Otra Y0Y#,bloc~1uYncaxeciSduran1f; xKWoJarlriH>r;V4UEUcbles: so8JsCHet56l.(4>= 2)u06l.(4>= 2)c!5bin4fni Ltcie0H6carNereCHtrolGtjournIy cli Vz (tambiguo)ZQtLW~F, 5 o 6Azejemplo: 7ZQtLW~5o 5Azejemplo: 6Z7o mM8rPo Xtancz2hSDz20%M22; 2c6Znj#oMkv^!%MkvVYJ/CcpsintaxiCNl 56JFjXelX@8lX:gFcre4EuUaQvtegilnC^ei8Cao A5binyN8Cespaci5ebajeyCaeM8qpulsh_sQ8Ffcar7xvacíeeFry s4hRevisa pHexi~o 6P@.Pr!1rerrorM,My @qe97k^o C+.Hdidoqe91a5primil7sado.Ft7qFguard4g0C:>Atpasara a vqi4I8IdtIdTFmonth_7/om4Epunt5montaje npV;KP1CPs;Ps;zF1hsecQ8ZNCzFvteg91espaci5ebajeyzKzxCbPpubTZqjXbzIKzIPezxgFd7D8Fdth5Ds~8yDs~1K/O!A;4Dd.o4A1_8oh6j8oZ_j8P:Zb8oq1irqjXer6j7,Y,Nqx!A0Mcan AixqhM6yCsoftware iPsD1v,reF7qlíney7T,U5pNlx,tr@DFJZVKPJZVK<epsBreztiv#ej0m47qpV<PiCb<K<atemporIBO1K<bPpunTo<@8pqjXbPUhPdnpbPQo<IK<:1imCz<:g<IM0C<xg/s4!@bL_xInsta2%9t.P=vVFallLGcriptográficX82tq%CmacJhTMIbxeFkKAve 73Sb7uIcw=K>=07WUrjCKH3ar5l5R=3hashKCargo.lockK>=3_o WjnpXZn75H3up_N2aados3u/ou;ou^~o3+CuHR,WXHE9jOrQZIFL: Q>5JLWFKorih=_8OF#hacia adelan1(7ManTior a w). xZWxipasaJ1, RA8esa opQB;húlti=L./a#/X1rerrorM,My @/t825x4hE!EDebian2detT4i1!KvVf3Gb7uIcw3Gb23DDfYe4G7JSfem!adoSe BabfD0apli<nFr8Se 4graízKDficticiM2:ic-R7_H8Hal: i8Hal.m8:JE AacabX4rse. ikcierrasyi!UqreenvírVtNOzd:c-R_o Dlar.P;ZD1v,1b7F9-mi1B8Cloopbackpcdevolvi4sR!ts.Irt8;6#pFalkinyT~>jZMInTrupQinyTQ2KgYjHuf.Y!t0dtjb,1yfjb>jpmáCgZasignaQnj%YLmpida; xK7guna lxt9LmpiLf. qLy uc>volz a wA9LmpióHay L8EqoANIuva3DOXB3Ey8.6d>Dúnico.lq+sto.l>2Ra.Yfa90qK^EqoANIv^m8.,2ar@inBjmimRdiSEcanac8Js6a RCgM9@ATcanant6E>YBA0hq~6os. Pu4iYuvaPHwZs=5w7XBC5~SSNiBa 'd'SSNiBa 'd' (Bomitiv8yw; l: 1)OrigGeDOrihloopback DVersi~0^K.CanI0lanzamiaDcya B2. #!2vX%.ckuaplicawX'd' %unXql.
G=r Gh/Vly muéve2ahí dSAdNwwBdan Lt4VzSo4cj/aSfem!4cj/ax;S!8!OaMaS6a/CU:VG02firmakdbJUpexNam@ElKkkank%0gY0ekMdemasi~grandek:a %Kk:fy6.o Eb:JU:fPja2nin0TA8ra k#1Gi1uTo 1M3i33.33O/02su;GbJt4i#KlimXi12%/YAle cor3deOO23DDf!OOiOO6a/f6xe 1^eSi1:%hAnBovAaxhp1G%hTCGOX#ou9CyK6OI3mapX~W^npa On7e,3W/oW;oW^aobliga4K,Wa i,nHtienGEKJFKTOg3l5s7.DKT.=O5bloc5TOgmetotbTiLNmetotbTnson <NhE-XrOrjOIJ:nBRevisvAaxhpgtresuelvy1vRma%hSi ACmodelo cdS,q3vR1.F0: :5J0/cliWJs9PYIJrespuCocV9@>Q0oQ_oQ0_8Pu4<macos<TlR2CCcatHge/YCpeaJ;o, 7su-^máxim5dígitosJ;o, 7gmpclavMaos ho/^lo obliga4K3aqlapedido3aqgu9eJ/I3IDK2clave BVIegrado3IDK2clave BgTBYCpeaTBI<vtocole/_1mfue rechaz.1analiz=li9blancCbRFC 8785 hm4249e7(XMIM24w)cdejóKW4Qduran12Tj. V3ay.¿PIO? 3bo w: RewvyNsaltNo HdistI5200 h !m3>2w Wi'w' VB~'1:F' +iLJw Wi'w' VB~'1'DiFc<EEc<EE; kc426absolunfao041FxeóGxOmi1zAXu9ahS3uHNisiguit: N. Ufr3a o acepnEqNu6GUa.Yeligi7gún UtYeligi7gún i(Bsal78ymlr)YdetTaron 2@Bjar0ni trY@WQp,. RR~y 0aráK;Z,.AvisEAviso: 7ZóFa_DmontH3V/6#e ppantalla, paudio ni 2NividadKpZha9Au:MW%.CuNkcuNk9<u60eluBrV3=e=dtivo l>Vo N: Ua ZpuedMgarte LEcT.3t2BadEUD<aprobaQ>pod9Ltarse12n C3DPusarUD6fue #J26H,AbA8ra J#oD;W2Y0w37KxUhdQnYPINGD7%Ye4scriptD7KniMBmalformoqdvDfn acces5m36P@:MqdvDfn mJko M3GOA:hID2X1G7AA^D2X<EsJ<g^ausencia kJFrg5KDk<gzk/Yh98/>/2Hw.2s%3PD%pD22hD4mJko M3VMS>-edado^VMd3u~b6:hVfcatHg57-7vi9+PYa; vcigZos.vi9+PYa; vcigZos3tCyKvducQ_8NAixeFkKA.73_A57X#or2recu-aQ^!q~y ucBALedan oarJ^reCQb6L1k~LocationCambi5b5w WreCQ~oKSREusuYGuwVqy 5escIabierta. 1FVc5AEag@3ce 0gar9!1naveg=pUa.KSREusuYGuwV!5escIabiernmmF5 m!1FVc5AEag@3ce 0gar9!e9E.2^7su-a RbytesSe <7Bsab9a QD:ecGuOosEjecuta@3XD2-sona Av#us4V:pasS6rQNDesa -sonaRed.¿Lt493b? 3bo m1E1 6debe H68IE2 ;TCE2 _iguIP1Us.0.h51-3RB2s,5;znú9(1-3)R+,5;znú9(1-4)R+,1binY-~GBsg8LN229f;TLy%:-os ZT. ÁbreqB0h:y #ir 5+es.#dNgmmirrdiagnósticoCprg89omitiLWy 1Uedh.cR0BR(9Baba ~9obtuvo F)
1linux:

1mac:
IPPO; 9dejSklugarI_xmovió; v3Lthcytarde9JSs; xB4/doI9monFP@q,Ovió: Pguard4gWAfIx/dSO. B/df, 3tLpcuUq6Droot.On: 1/l_G3a.On: Pcre48mOGT4Apple SiliHCatHg5r;V:
O4T15 o posterior#autUi<D20I0D<. ZL1mecanism5prueba vvocSEerror IjZqglobI0%Esa opQFapT#wvlinuxP4vE. m1_0:0p.P4vE. 3Up.>ZGnsX-HKsj>DfsjeNp5,fyK-20oJ_nX,KLNLzN6cor3dGVwHtX-HKtj>DftjeNp5,fyK-20_8P0McZriet8RorG!SFt-D1awv#derkahí%LGFAH-BXDwvjf%LGFAH-k;4A-e,v@B3vtL6A9hace R^don0=, mquítalo4rbZSy Blist+usarseFtx:hfgN%RB:V.3AnsS!xUes.bB2FA0amodelo 6BY@WQp,v0VyWmtrbx;óeRR1.3y>:6y%s3y>:9P<MalLy%:95n solas; mcjlBjVJrew2/MU>J/XU9redirigiSmaP<#J2li9algo distI5Ea+Ddr.11DR7_Hp,MB6y CsMB1.p0Vq6My#o ACL.p,2Xzjo. Revísalo fprimero.N,ahora #<.._!U4JporA<bibliotecyA6=n 6ashJqfmRgco#do..xhacer9zs..xhacer9zI(códig5zd)+X#+X;L+d;hash Bo+6d;8+kao realPN: Ua ZpuedMgarte LEcT.Pb3MAmuWre Eenlace. me9_mWmenbESuto.Va Ysegun7ni, e-eoot6v#Z4ningunXqdosG!Skrtxrestaur4kqcEJA8Ro4rEJA8zpoAfun+Po antes, Gw. GRzvolz a w.Wo Z<, /7IVly yskdgWBa lleg#la ev%<kB7envi49c73a.Wo /7IV/y yskdgWBa lleg#la ev%<kB7envi49c73!i._2Alada, 9A2ErAusa s.E9sie0sZvgra=O2vsqMu9AT7E3fijo 2, 1yy TTa#.E9sSinvUy5~+Dd.3invUy5ObCs+g!usar.=_JgA gZuR8;3ar5l5R-H+3H8/oH8;-p+=G0-iG08npX8n=~J7qFwosE9JOrQ8IF+: IegraQ0+KJ+WFDHfuP-3K^Jn4^5+3@p_N2aados=@7qFwos3@/o@;o@^~o3+C@HRBag5h/J@:B0hHum2wlL7IfinuzkgenerIw.B#ir 5wEj=p=ema, ag5^reposi45V.G=r JucCS8+pghG6segura+Hd^o 6seguro+lh1xYpolíticXdK+^oIxb2políticXQojGSb6qrutas AadSistraNCM%NCM7Dlar=ZS>f=S>-edad=^o1D8647YYpenditNB864y 6YY1Aada. o^sdKja.Y!T0dTArgumaf.RunfHocida.4@6re.4PU6re.Ar@6>>>EAr@6.B+.+JpEsc;GJ.cja.JGHdfragma~EJGpuserinfo ~EBus4q%s GCNl.m6L2vyan170RBtVerMcVn>@V.9earonxeóFP7a aubi<final81;9yet6kv#Zar4Z.95n 5a: gz Idobuscan %Auwn GF2no. lnunc9reUa 5a; TApcVpróxi=z A1r9U!Bf:4WElahora #<, !don0=.l#5a: gz Idobusc%AuZGF2no. TApcVpróxi=z Al9U!Bf:4WErTu r9jSkubi<Mu6-o X8zélgN%1.p!%
SOLSTONE_PACK_es_419
}
_sol_load_de() {
    _sol_pack_load <<'SOLSTONE_PACK_de'
en es te er D3DSist einD@ausT  dSt _n7 d3n8F1CFd3entPaketung zu  AB 7 dSY und 1t d d1_NJournal1wurk2denschauf d@Bh6hem unginTg-oId0ü9ellmit a en.iertereitfehl7e mN3AkwT-BsAppvor_B#programm d@2VU 7hundaktuyneu2jt crverim gent3~stone esthat jt6FZFenn_e!1InSkonn2 der:DTsioe 70X-G 3D2Einaus Xne Ois f~X7trag Die Vertmux_ U-PGmwird U3Dq^ als K1enV473m Starione>de t Fvon>tchrl>esktopgelstoX ~wbarob0WHWgesCBzt1Xs sSCgbtitäD7SErst7pLSW71HyPtSchemaichas werbsol-%t0bAg et Pak2ch altDatei#1herJfernprüf, Hs Hge k er/pF<US#programms>ort iVFnj0, dal geb lkiw@fehlt~cgvDq^M rh@etb0,OPfüiesmiUuntjournaliültigannManifesLinkzu:Prüfle bAgrnerneut Bev erk d0ersd1U1ware 6nur jt Zl2^7 Fun1 9d1dikPD347Y-~stone^RHresjF1k>Ie , umB_d k!ydZUt.6c+csigns0>t bereleUleBAgehörges ddlattforCompuRAasänstanomponnativEch~zjn^Yind~cZieldatgeaaktuoe ignaturist, um 8fra(T)ig 12Aetzollno4JhälabNloss,BKoIm t x~si~msisi0weizur t IenBinzwähniebRgv-Zbe ddhinmelÜ9erxe 1vom endin den, 6-HfD1zum nAD3VGhaHass~stone-Cg DpAer/t tragL-!t5. YGAusgabna4kCoYphe qF%ad DeCE ohne .DTbQL0ehmigN t,QGj19wählt, atistallRstallsstimm.is9uöffVbaum 9gewähJEKLJdatei. Nns dB9Cobenq9cließ0_InTCg Me enk6F4wWSoppelbrauchinNM0Ae läss4stkonn0F~XJl8_beibeh1_b#~sumEEJArch>KanangAgC50H7KerhafNla0nns nutzen. urückisch den#, a96zwermHzHoCX, . 84Qmuss K@abi8Aredh-F24Ne abzui8mass aktuo4PWAXn.-JO.ttjMwSbeim ueArtefakMac-NLgFht iH#9%O23Llu3qDatensatzFürerhalbordngefunbKLendx1yfZeig3Kbe JihrhOwPe Um 1gljzuKd abIm! selbstOdhBrows3Revisiizszuut 4KopfVK8bank; vevJuoe bleibt TzjnforEDigützfst;mmenIe-u5ZuKZlt0Ile msual0Manif3AktuyDienanEvt EeVTenArtefakt0=_t6v+WmacOSmanifest 2s en; cnitUlp+han60ZaXJp4DigesUngültigl,OxPe Arou2wurmWC^!Vbaum4kIi2behwXIC_dVMac^ProblhlesvBYRou2kripsiehMenüSobaldefalcreguläry(RfemehrÄnEweisere ächste %en0enG5ene atalog0K3burchesUu2Q1;AH0J~bot0sUz, 6BOH/6@X^#cnsprU04cKs mm04+j2VXsc5vH4-sKhelv=lsd dh8yehvU@8#sh5mOM1fQz5jdB33q5!A0B+EehpqkrI1tZ5enW9JK9t. wirdl0YB#L, /Z sSY+ s:Q3Rx6rienIs ben) zX,   3) L#Programm manif3et ir  1) adNdZUt. ,qFühr%adCommI,t tet0Pin .alN8<twKU<tVgcs ee mie ggle Es TzNutz8zr2inS 2-itektJpack/nKbev 4bWs WM<ujw#/7vy:l2<+:t.>LBootstrap-kA-Sidecar Adresse dFeldHilfe OptiRolnUrsprWähnb3ätiglüsselerfolgrjatomar 0;Bei00Fakzeptstange/0geXnTcgve KoperR4;xfbroch2n dP%-jRst,KLen2IG0ue6d .=PminKznachE.Oah3bewahre QDat7ame hUr2%41g7mal,Tab dKfQXZu:kusokw0YdZ9ov gemachCoE drückRzWieE8soordinate _liefer2, G: T)
QLdzuumQLalun--StreeSwGerät krnYsI~ Merzeu0.aliss~stone^ dFhHselb0DownloProgramm6Ws iültbaDisk-Ima9stehAusgewähMno=wt JTerminWeitluunvfstJdigKabfraDKopplplinkvall1V(6W)
vall1V(6W, U)
vX^ S>
  2n_
  2ng
pnurBW
pz>
pnurz(inklusive =al, plLDq-UmQi)
  4nU
9Ausodl6PHome-.is FP@AHfQ% ,>PO:!Ra-3@L h2N#pe1Jo_Dana4SsUueX dae7TrPO:!Ra-3@L sD61stattdess0pe-.Pt@>Pt@qUm~tfertigzus0l69F3PJ36au4A5gPcqxgHAqOxgHAqA9, PmED:1innh fMinu2xAln~aTO 5Pleer3cZ,Az~r2en
woO@0systemnah0Bootstrap6. <t5>YX;;xZum BehebenF4B/e-h.Ne 5e X0hälHSperre 9#Q,cRerci0währ:EB; >ZTt-itekturNg3PGm GtVVm: _, >KTVDT7s Bt (F: >= 2)DzNBt (6>= 2)RASlL kombinsenY darf zSteuerzj0JhWg Scli l2.+tzubj0(Quoe odeutig)w5a, de, wR6, T@3~l. _BeispielF7w5a, deRw, T@3~l. _BeispielF6wAl>kYsowohl +OPbau4+K0beanspruchtk65;Bc@>NeueskgALZkYn=PZRhl<2Sho-RPfadsyntaxXHP<CFE_r-PEeC<fHPz8N;2.is ,#DLCtF/8SQb>G8Ne +OiC/GCbusQ.a/8+Qb>G8~2Mx9geworfj4ler-sKHuorfj@ZmS~C. me dwNlaOi l.IxB,Fehl3Rl8-ivNHineinh5sadresss2SQ2C8~2-iv x2C.@inXjCVorE,nahme IOCzKopS.#os E>erC4@pHmp8-sshmp8!Mx7Qunm_gNC:NhJgepunkt JvJ4AbIt ^cH!Ikv4kv4v4un~a2+vCbusQ.aN;C149oVKCzI<2c4%Ez%+s b49K4yHabgefragC5Kk8LxabgefragC@_5Ki,m_1H_56enj.y@hat, y_.ECoCOIIkNU4oPfw54okN5I!2553O54ixlb>Y.B@0~0ym5Tqe sZuii,Om5NGen,Softxe my>,C0gX>5!Zeild#yOdISho-htc0f5~0xmF!n>4bE!IbE!4VnxyI29Z~sedHandlerCy@inXyvy4KkLJen1;1;5temporäry _NlesdEJ429Z~sedZeigerCyFnxyIdgefr^2c;QrLlxJI2,rLlHJ%Ey43Jl;4!+abIt ;<f;%+s b;9K;5WxyanhandV7U~C. ke P=er1Ie.vNrxj5kryptograf^e ,ALWkRo1;Mjen4VPfad WexXst<ab3:pGmZ3SymlinkXf7DqW-9s glNtrag _W-Ut 5CrayEU2IagOZCargo.lock-6EagHUMRIK8iEaRM1jZWHQkNträDVaeHQ=dQ5dQGaYVuGIaBtm/EW4#j,ap2Cg.Ersu5,a#>  - dq: 3an: dqu4Quo-#iMg=.ge2< zd =rG0<0(A6ält!a). >ZUt. w8 du; nQ0hastBNL#e I h, ume=3e 0Mjr!IxB,Fehl3RlRYZbRFDebian-Kn0M~tenRFMs8<obBAi=Z56 Wp456 W6kfOzugeiet6N^Jpackt0YFjUn1AZP%-B;n-tet@Zm_gBNpq6Psimuls!K-StammQFRxOf70D..Ben:N>.Bv>ie Q.;hyab,EgerakU2wurde. w8 du ihn itB9:N>g::1lei+Ports .#üb3Art:RxO6l2m.yHjC,C0g8URL-=N6zVLoopback-Hosts zuwigF2=Status qm^=Status qSHerflamm^=HoslOtF2Inj!1Fehlclag + TNLJ0ZeiguInj!2UntbrechiE- ^WOu#OisGHt U=Ht WU<W1@Rfe</<YorZuip7träD_@<2<OYHzo% ZTtOYHiWSCDd, be+ du 1q%chstOZYenk2Lsind LZu:kus1Kbk!k3Dt sJc3X7deutig0k3fRu43f~1D3G+phase3n34un-te1urD2I,wN2U2FFKandiT0AD55GMV2A6=!QRxG^,OxvZXo. iWd. obBPGm %Z, Af3senQ5!f VeC_Fe cFMCrm9wahl 'T'rm9wahl 'T' (umej M^inQ9E; MögpkuenF3)r!-Quoe 9IGP3Loopback-KiGrMGP3,GR,Aeld0nB%w.R6:V1Anw:pOis'T' DlzutMögpkur
R6beschreibv; lakQ% 8,Sjtpa dort%1oOapzr B0Ftzubld0können1FjemIMAen1FjemIM2en17OA5I;AlesenI;zeigt xb%9bz/Ai%KG!=%hl0au PG@%2ey%6VwO^W%6Mgroßbwhe GbwG2JlcNppzuKdbkI,^T+deHKinh7nn^TU.GsQoEE;UkA-SidecarERE=DhE8Fy@sau9e k- kTfbDI7YDCBJ3kn6eI7Yzeigt xb%9.SVks eVYUk7f#uDkO7Zi dir ihre Ce wankh1f#uDkht-Kp4kMi-Dz g5MyzuiqRIK8qRM1jwXsH7=d75d78Fy@m/6Q~d#Jh1csymbol^0k^#it g^GNR^%R^Lock-Digest g^Meta8^MetaT0sind -:lt3kjJsfErzeugerSD9k>k.7Zi dir ihre Ce wan. kdZc!Y. W8BModoinS+i0wurdeB#a;-.  - g: 3tn: g/cliuNeu3e M g5An.e3=3zKh1FormatK1!ASKhaU@!!MSK1jdSE-KHermittelCE-GNBtKyks.GNTKsDRV4Mviele StoenR:!kSchN aDh!GFe G@4.PVfTKanPD4.P:MirevisiVl:XcN-ID0f7Qet+DXcN-ID0gM0NTKsDM0gQProtokfn091 s7!/ParserE=-PositivlXe DRFC 8785 abrehnt a8!6miens z TVIs. J 6zXin Ges.Rx währ:EmLplötzp+o V. ze Nh./vjen? antwordla: Mehrstufige ClNn-200-Coka mD25K8LTEuf, 'a', f-+'L:e' bdq D5K8LTEuf, 'a', f-+'L' be DaWertaWert; =>aab~u0VpfadYM stL +97rU. Es Z>Ut. LIe wegOae@-KdardmäßbP5.WeEbNses: PZ.m2<Alnimmt~ g:d :B_aZlt_aZlt (umej M^inQA9. IenE)_Na,csitYXnoch^Yd;:V9t.M08Y1BV#GrHinqGHinq:NZ51ele M-7gehJgt.AnimmH> dIBildcirmOPAudio oE dwDq-AktivitälJge0, bis dufinE% 773.o, oeo, oe:dagF28fzulabBetrxssysthAYg2GtlPZ:meUP6SPKlick sHN8.KL6OtGI49+EAusoLOCPlanVKbevs x+u:v47Ot+ M0~1Wnn5%xinE+ fl044Af3CQW WFDenPING SAf3BShwAfers ,AFjKi,t /W:0!Zugriff. HqOS%ch.qwW:0T; j.w8+AL@e2Jhtprogramm 6Vpaketl3h1A6Vtc_d5_+de2.Fehld2in :h0Formattwv<2I,ttwv<2CecWBd3HostSDc/cWg++Mtc2<y-5QK06T; j.wKuWnvmKuxp>8~QWDCBXkyXsWVorcau Zzpq+0ommrVorcau Zzpq+0o=4KLProduktis-l9As7ÖffJp3PfwexXst<ab3:pGmZ3symbol^3kFEWf4Y;BrL@; iNutzTQCDsmLdInE>pan.xvZLocR-HeaEpLg=RAuthority bei fC/enTR;M d#t8An+bamQFvHts SlIeoffrE^PKwtAgJ09BN/Browser d::ts OBrTR;M d#t8An+bamQFvHts. lIeoff0SP/D4w DBE^PKwtAgJ09BNmFhyOBrY:BAn.ncru2qBytesRo1Klkeit Ms8rzezeHNbQPuon-j2@0a, lngibNSr>+xe b#e Puon 7H#!Y.#049oen? antwor25l>=-1-jUarfNFJhW=-2-!Lc=-2-2n 9t cLJs.g.n s7L1-3 q,_: LaDNumm3(1-3) q9X: LaDNumm3(1-4) q9X: #Binärc 69EntferndlAFV9aO d7Tt9;O AÖffne sie1.G0SeMerh5rIVorgang B4st AC=. beach+Diagnose+dqg44smfNpLShwlT^qa.=AbwjL_X(-t2derh1e)
2VLinux:

2BMac:
/HvRw_; 1blieb anhPlatzeXy; HQcspä1g7mP9ebehW;eTcx07Otevy1Bal2O>/7y: wNsij1st, HEpjerC8. um 1Mjudzf d:RKonto-, Fbroot.8:eTcx06AXV.8Gq>2d K6%nSilicon3Xky:
26K15R=er=AuthJif!Lke6TeilE>. wdqIT3mechanismus 13Lglobal0ks absnp vclag0l2enDde I gilt zVLinux-BenIyHUeC. PmEs.obrIyHUeC. Hmrw9.Qa6WFVPGCodesWPp@B;le-IDPKl1/team5/i,ZZb0-_8!!MG/5/yWU0Fpbd7UD.MGCodesWMp@B;le-IDMKl1/team5/i,ZN-_PHibtif!Chha;,Exg H=3PfolgUha-Kanal. sdKMbeh5u#rqpLD4-4P6bqAs6#rqpLD4-4PZ/RIV#AsDM9udz#S9, wod#eX dKnno3a, wo 1oS9./4Y7V@S67satzW7-CQOjedo4Fo_oca-Y1Jor8J-1Kb0LMAt.8t651=s:Modos 7iend;:VZUm %Gu9:NaOi^Y7t75.M08Y.8c--9t z%s8c--uende0J0,5;<.w; Pjek%Y%M<en5V!-CC<t4VIZaußh s:freigeQu.brtruet5+ ot 9yetT51bw6 dE.Y.Of70D.EA6_M, ;~06_;.E9, a<=!dvIe.EA6vfstJdbAm.#pa..yAYjtD<t.LS AXstart<rlfBibliothek:tjF@sQT. jtSSH/0Y.LC/MnehmvLC/Mnehm0(Exit T)Qp7DQp>f DQ4Ih0Dig3-fQX!fQ6:ech!VP/ Z:meUP6SPKlick sHN8.H/NqA9YIE9zuQ_P#0Einnh fMinu2DB#3H1p^Oin T, /RI6ha;zgbeibxg H=>Y;~-CsI7Fyz~le0RDz4,4Y. DzhaU<;. D<funktist ywSzu+.;0e-r9Y1qM%chrdabei az5, /inB% RR/ZTge,7Lxtet, rangt nz;PX. TM703S, -9.dabei Y/vRR/ZTge,7Lxtet, rangt nz;PX. TM703S, -9. w8zXgekrt okrt %J FX,e/@t.Dv0Se5JrMA_UmBVJ~<un.J-xFNPräfix,EJ;,KOs:#o.Dv04:6invJar 93T.86invJar~U9y6u:v.qXs gIn :X7trag 5CrayEWU2gLs8LF=lLF5LsWOZW6 g5I,ZW6 RI%gU Rq~Xs B0703D4#WjJsfErzeuger-gD5#W>  - U: WIntegrR g2n: Uu4Quo-#it gU g8qartefakt Rqs8Hkaeqqss B0703D8H=lH5lHGa4Wert x^HBtumzA%zuzucQ9:umB.G<PQF:#5am Ende, gewöhnpM.um entUpTer d:Systems Merh5<cD.3Repository %zuG8+QAb6beschreibv8htunJer0Pfad f68YPunJer1S8fN2DIQGxplinie8@^Q8xplinie4l,tree-OxdPfakaußhVZ0Berjs4pfad bdz<4pfwbdzm54J +EOUt5n5@unkonfigurs!yN/enmOD.unkonfigurs2y4zp2n3B. vm2p>- u-s-Handl3U=-s-Handl3WUUnbeS!ArgumJGUnbeS2RouteGN8sYbeGN8sYVbeG-1ur ,>G-1ur VUGG1Wert VTF2-!URL-=GUpgrakuURL YP/en1FragmJGURL Y/xUserinfoGumB%s inF3Sho M@vVariand_Xd; 6^2,vQJB, be+ duf9st.Zj7jR7antRuOrt yLmf~Isha;1nn4d<;z<.w. 7mPam Tag such0%Df=zSj0%^Hintgr;. d<start2nSm selbst =.B=e Kläuft Sns0hU:Xs. so 7%e9Gd<YjtDanhbis8ig0Ort <tGd<<t Jw. 7mPam Tag sucht 1Df=zS@%^Hintgr;.B=e Kläuft Sns0hU:Xs. so 7%e9GY. D<ZdK<t, wo 1oinM1~-4,. kdwZc8Y.dwAi
SOLSTONE_PACK_de
}
_sol_load_it() {
    _sol_pack_load <<'SOLSTONE_PACK_it'
di to P non il 1la ta pxè re un .j<ziTGy px~ lo in coninc^da 39Il una 53j<Z : 5ma le che Z=ag@naGR2~l'Zstacon 6JEe 1 y#o 090il pKDLa ti te l'lnel0lM1 0tersi ~Itoer di1o app yifF ca dalVi~/K1appere 4a1jk02ale JmdZpdelllac1ariserha 3gidYKaeVi c Cd85il/i +^centestcorl'zso li ~e~6hta3j6W33% G!Kto>cfirTono 05H0%U~xverzionquX# à entiinazstoneme ~ pA6dZp la paoEe+;1de -voce k=taC5e 124 U~er9pAl !ssimansolvaltmuxzstTfile a^ 56coy:directoryPxinibile>6uto, 7H0Yfeso N!Xa/ registno ta.KA2R, +KnCo=1h5bp<C1scheTacchetricev pGHu7compelemenalberLatrochidi1opri0psu toAsua 3!idKondisquelindi4io sciaAzo (P)ap~Zi_taAgesV44. :. uL'6aNocj1, T29que8licQdq a deiItiv;Gto!criprova3può Non I1do tiv>lsOasposc1caGrri Jfiguralicafe. rispondFfD_f2yro 2MH0gad 48Ei brizzra erGI3G3de LsomUtLo tena B0EP; all'un'46sc7L'hashMtoOJaaSTanGa ea firmaDo oppuApiù canale ferprose va sal0ccohP. A4ai . 6d4d2FN%/k<ao hb, hmaMta^D9eOVsOa @OrMjAB:npradeiIn/o ;Eoutput bile pox;siTWmUgiorficabKut%882JPtuo modisuo rimuoZidetdegJlink 6Wpubbeo gestiavviZl2ve 3iDKmJl0ettavia -2mac ds.~lesistoperaF8wVHutausa PvaClegg/,0leggi<) gBk8iANcrefZsioneve0z.%+, poi erroorinerratoa acodice poi 6risenzuno 7x4.sostitui4lfi#: bI5N~NisO=vaAcmIZkTLzql'IattgS,AKlSUvol7nuova W^#@Arimuovi<@skmkRr2:, IJf;jdatabq#ta+Fanno7G,ruoHPcQfRD@to_ers-tHComponbootstrap sidecar HevEuQtettuEx,1Xoone T0esegurograes1e desktoM!idraAhTprepabna;riQportaKlesupgtienTcaNo je gine .jJrase Il/HstesI1lHomdisponiunta3B2vizi~U042@MBIl pformaJ2va6^Gy,W5rLqC-ati q9.rovaalt7Kutc7rizriuel'X2K3Osci krobleloadlinkti=1^ pra nohregolajnabbfinurogIc1co revi=.aeqino browpo es2e EseguOrine UtaFera a i ~H0#9in069~cosa  pertoreto. ché l'6l'Dun/sopra2e l'L2o 8B4c234+re8aper2Z4yIJJ4z, iCxMWdZ, aM0Hdbpsce : Zscri: %attiL'arer, gewz0gEMnu^ NyO25kEqk=QavmpmLQ5e bjdeCgMmHgp=7UfX5YC/tide_2RMAvuNW  -   1) _0JTABE,WYscheLEPv<  3aZsion0bIY1S3bQuXp<f;4da^ pinurottaon+<pXrFLqM9N6OlPe Vdbrecdup0hel8tramioL'z#Xl'6c7L'z2gJXmC1sK2a>ritdd7Dhostoe>S3JsetoreDassull'>ZEmo%itduminaleweso-WUDNvseJLI0JR asyHiCAZdeve M(ruolo: URL backbundUdov'fuo~Q4duranomal,dopo Im;Tshelltalogo ultiTrisul7coordina773UJ2va , quin0, Vilo CcreajJnes=4runtih8Crend/oFrarAL'FaD,%numero NBG+5_Spremi PFNcommitt; nessOiay6_Kmnprend/GPT!ài%QMu hV6Ldomacos PaccK1#simbolico 3l'3pr^Ic1co, f: P)
Imo:atomico an:5TnA9^toe Q"abbinKdi>si;o"Fem7ES.3coinciattafor0nuovartefatournal1nu^3_lqui soA0AimmandiscriSst9gidUn yrl'intecag@na >0>Isospannok<jsecampo TroSetcollegas3restitui1Ktut1ciò V9#(<, _)
Ktut1ciò V9#(<, _, #)
KzEe <
  2aHY
  2a<
R_
R9
RX(include 4-, do rK_)
  4a#
F_hoh8+A0sM:ai>:ZLLfjRt:ZKr!=GkeWd. Poi 76Z6.LLfjRt:Xr!=GinvecYr.LIqLI7:Go XAp0zR@4anVY9-fY6u5Rf6@7f6@7uuB%_xE7Bminu1fTutni C%sVcn9UXlaea7TTG1vuo7IP
iHEV4O0basIlivelHY; X6pZgue :b_eggere: rj7d0.Un'altElGmblocca762rzg9KarI4d; Nvl.RrZcgNCNvbili: zY, <mWGJtrat10Or(p>= 2)8GOr(p>= 2)g-Mcombf1dRo 4g-s/caratui 01llo.9<6< e cJinsieh(lambigua)QY6pu7r, 5 o 62Aesempio: 7QY6pu7c o 52Aesempio: 6QjZ!2BEsia d,,do sia La6a pGto!8S; u3K nifio!uEQl!!uE%p:No z/g@Osintaxt8 o TFGtaCXAd+WAdBNo5Ad/qCeODpreparaDetet7zH4G~5H/ pubbli#dei bin1 5CeHspaziilavoro 8H2>5Cespell/ij7WCscarkevuo7fC0e %kConP^ 6Io 5,.Q0LgQali k~soAe ,CL2q94DaQs>CLl'arQvio 2jto.C62-<AOcopia Kr@V4Ro.K5KwrWKwLWCmonkiB9un pun10montaggio AxJ>wQ-jseH=>=>5yDinv1a7K5Cetegg/Hspaziilavoro 8A;AeLwQoeX7wAMwAMqAefCFfB5CFfl'6=X5q=X;XC9rP.CWVBuassnvkFH5v.H5Qx_WvpE.relws4CrinKleti -ri pwto~!dYrUSi KoGsoftwfY4Bgl'Q>:gr+WrUrighe 2EdaC0ZLtua 8rCrWrBNoW<A_KwQ-A_Kw9.5WxLGgesa92-xJyG~wyw9ntemporaneo 8legg/;9Liwa9.Awi5xeX7wx4J.AxL/o9MwyE.96seH5yrq9MqyfC%C29rispet1Ota. Inc^ OWln.Q+Ze JC%crittogra_mf5<6U.FmacC5=Qe T%aEZvN8:=Erela;a U=4Nell'LsaskC.ray x4RtCargo.lockF4L'sbqdkq!B_T@D%mtiTtwbCwbhl's=toTctoUX_OB8kE,dcui jedotto3kAJ_,DZp ~_cRl4pi5%HgIavann(uprecedfa b). Nm. fhai pass;:@dsrn6opD86l'Af.@S3=30to; 9Qali k~soAe ,3=IGso<JfronkUSi -Debian<rilevffp9C7Ql!L'o=/L'o=3Bassoci;hNi;mW1:#2FrattoAtt^B1a.0DzC05Serve Oradice fittizia ,8.DYgrRGO5YI: qYISZY.DyKsxVv9.ena pbfHQudi8: qLBK, inoltEUporoEoP:g,RhaiCre.Q6Bgl'Q>:gIFuJse1g8ytloop0%07L4074H304y mJ%ErroA;K1VPubb0DiT_nInuruD;K7LEqlM5D6SNlr0%BkreMan#wrA2=34FsbagliatoN,1Kr=m2@bvoci 0assegnaDA2@laSzHXvtala; EC9PHuo@,repXaCi sV+9ra TVbchi Lqu>ldipendonor< -93ra1oF5:BMhTunivoca#-U previc#5eT#3fqK1#W#3OarRimprevi8Zp,-54candid;5mWR,M9lfGcandid;4hTk8p0kECKti. M<cbiliAfJC#lvQJdmare,FbXS, 4jVd7XmC2SSLD0CXa 'P'SLD0CXa 'P' (8hk4Mu8y; scelte: :)O2VO0loop0 VVer=GVCan>0;XoSgrS. tvfan4%Hstessa.7_h0mQ'P' MtEUscelte.
7+vi<; sc1#He T6lì xFpercdue Km3possano +rvinsiemeS1^Aogni @SSLCLogni down6N-L5mpT5MZ+pun73#/v3D6ZixLYv3sF%/3@esattamfBz5viZvM8idov9Pppo grandevDOW1vDBFo s00x%v3DnessBc0rLasem.< 3ripor7OqeWhm.<h9DWo mpT_nPYNP^NPEtAl PEhnBQMjEpuli7YuEGN#2LW6+E3Bassoci;h.5=Z+Epun73#6h64G8:Y/EPp=~w. gl':,k+POi+/87GOEUmmappa 6ei ^d^!BY0NtwNCwNhnBUXYkayloAE@Ba%R/mNcampi/2qp0/qR Glockt/mmetad=0;YI metad=0/3sV!i0hOB8< E,dcui jedotto3EAmx;zi>=~w. Ve0l':,. Dopo avx^15ma!kSe pGmoT9rima8inM8 priTR:.J<,Jk ~</clicL'AWGUmri>8Vb#l'AWSZHBZiBZH2taQdetermfjW0macosO0macos cta6C0ca9R-C1ct2RsupR4Nmaxmicifret2Rm0@1i mohwhtBNcR5lfestoNcRm872q !UL'ID L1e 5~IinGporatoL'ID L1e 5mO5-C1cO5UOirotocolHR_1ManifF rifiuta1% parsxLwhitelist TFRFC 8785 h0p6H722(D9,Hb)7b#46j. Ni d0.MD>? 3=o b: ReDasa bhno odiZIL200 h LZL'wX2'b' ~;^'::r'F4~_L'wX2'b' ~;^':'F4~c9B!ore9B!ore; gZ9kFaszu10O/:7F7VItoo. Ometneusajmo%ità predef;7r:No z/.NépXnPvKyYo accet7B7EsLByUBK..hai BalcBYn.hai BalcB~(8hk4Mu8: kOpaiy)NessB~-rilev;81SgRné 4sorimosI>QF. RO:FGpY.AvvisoSAvviso: 2jSt9L9Wmonta5YX3prende >%Hschermo, %l'audio o %l'-vitdsul kfinc3at;i quFe fonn:..Que8que8sdei due S0gNsisteTR;o c1LgaX: 6Pgjba8BcwFJnetuti.O3@taSu,pO@D@potxM+tokiano G.,3Rutilizza<u,NJNA-3JdTeTF5pyA!F2/L'n-z1a dl'IAC+lPING an!Iscript an-I1zpY95taURmsuiIn1dVl'accesIM75,yYURmsuiIn1dVMKHo Y++ErMQk>Z2ErMQMs0%mquery 3segnala1VB9assntq>8SMO65taMB:5toU-L0byUSUMJdma7QA!I,@6oS6La pG1pMKHo YI0YW_Ygispea;xm2TFm.armhca9PvUPvanteVwS3x+5anteVwS3x+taL'l2TroduD_5CAlico 2Qe T%aEZvN#Awi2EWUs4JVhbEkayloAPHuoper pouJesamfreNelqTt#L2htDLocationCambiiFiwy#!v4hRoButfte ei~er, e ji p1z-n;gZmetoKagfY09IQKsxaK.v4hRoButfte ei~er. ji p1z-jic5 %Kn;gZmetoKagfY09ILzv.qTt2supRRbyte<determfAa qu>pG1.arJgVi fileNi+7sjlersona Vu2dgypassa hJfigurSy jalersona7OP.+Ab.w? 3=o Z4!F1 3deve s/5al !F2 CORF2 _ugu>a YEs.<.SSc71-3yQ6so6zY: SOSYeFN(1-3) aQ4gR: SOSYeFN(1-4) aQ4gR: 4bin1o BM#8qmoD.5NC%Z9UAppqsOate KoU. AS ciascO89xe H/gJXMti.QGl'I.Mg6diagnosti#,r4yo Axe Z.htanh.ggide 8R(att^7otJu1r)
^linux:

^mac:
QMD>; jlae;2eraDw0Tto; 7dubtardiDjyJ>; HTsNJDjvt46vecQa 6DNTto: Qh+OimpocDVgJ2ve:.FTrlo@so2account, 3cohroot.:: HTsw#u.:: Qe5Z%Umacos pAppUSiliJCa9Gg:
%pmacos 15 o successivoAutecaDp30ta4umin>fa paroa<; Q_4meccanismitF 3evoca1BkAquKglob>!Quell'opD!e g8UKmlinuxQaprilv. i47x,.Qaprilv. 7u,.HkM#ApDGo1ptEV01mptteamtUmq0UazBL'L#D1I +9r23G3dVnJLWY5sDGo1stEV01mstteamtUmq0Uaz2taQElyIPFDbybaxstenza:4r2segue lbnyJerHUzcanale!dtc2u.ru-jbnXrlo!dtc2u.r2j-Q4p=n5!WmmaGkbZ prenderHG2èj1iloo.s@9-e pron1NusotDPpotu1Wd. Una _^15Tbca1g!bF3rarla.cEPj1CQe.@9StpG4moTMumfta. orimosI>QFnMrla@254s@NSFRO:.chq31P.chqVlc<Le .qvX4/e; iciascO.FXrlaN#Gdown6qSI38NjreD;3c0distribuDJNA-elen#qualYVikPy.1BRGO56Y98ue vW98:.6u, u9lf0vf.6YM-GtutbConP^Hkb.B2Yora Hdbp=.X-WDarvu, percU2vVlibrerie V3sVKtekKlYRe p7dscoydo.Xz7a V^SXz7a VD(o0ue7P)z-WJWz5m3rifzx37ahash XozPB375zM_realepX: 6Pgjba8BcwFJnetuti.p77uFmostbBlink. iz8%_xE7Bmin>.Yc'9O;lEIP, fat7dsY. XUlascerdErambe jsonobaxstenza:ZsDPpotu1qfjWp-gXbo.sXPpr^G4F, Vfunaa jSma, Ib. ts.e,re.vIK 9, vi trasdi#De 1e ^. 4maui>W;esa gy6o9. aHV-arri+al you.vItrasdi#DqXe 1e ^. 4maui>W;esa gy6o9. aHV-arri+al you. fXwEta, vabbina oyus;L^.Que8W-%kWmTESn%pattuale, VsEL2dkrefisso, 4Fe OEbcanqeW.Que8WPBinventario 6kP.L'inventario 60vWk8utilizza<.=,A Ovoce xiC.ray x,!HU0HitwHiCUHUR ao,paocqdiq=cB5Usomh0tYteOcBGnHprevis184meto:d'liroduta3cAJ#,Tmux Integration ~#cRl,L's+q!!U0+@D%mtiR R+5Usomh0tYte0+tw+Cw+hl's=toN!oA=q !!iMito8aggiung/Xu8:89^aeueo G6p,fine, 0zi1b.8H/t%1VGsistema, aggiungi 4repositorytgSm2>8+vi<8@un pF0o3sicuro8@O43sicura8PeJ3powy .18VM,JJhlowy /oIaldo 0b#perGvFerni nJCtiC>@C>8B+Cre<9cambi;Va6<W<VhtoB3^125p.B3^12Piw^G3dn. 9_xEM5C+llLAMan#wLAArgossJzVia sJoeutaSNf3riconzNfN3riconzArRGQH_SArRGQTmuxSg%%ScheT^%SXsMto.L'^@Bframs!SL'^@u2info !S8usfUzIv8Smv1anoPFRUthyyifFVerixpE@5la.jWtoItoCM2qlosiDprevicra 43ribp=FD3H3ficherào.jXvX4/i. O_al @4cerca4O~e 6K4IseJ:piano. P3vriDa mai /on~EEIuIal proxmo ZY.FZ-+ta>maticiSLora DuPqlosiDIcui vWSPH/o: O_al @4cer#O~e 6K I0groundn~parolroxT_VPvDa.FZ-varloSsN6jX12è, IbtDb. Que!:.42lTGti
SOLSTONE_PACK_it
}
_sol_load_te() {
    _sol_pack_load <<'SOLSTONE_PACK_te'
1 ్ ి 1 gG+kiJQLIkకcI ం న2ే ల~ర్దుzికాీ రినcdచిEర13Y్‌స్m q Q2L.PXGఉYNBత~J1Sంు ింhయఈ లేచేా క్ల1ప్దిిక్రQలU నిZW4మJRsRiఅ#r1ానండ్యద2డj2ఉvEQ్Cయాపో Iల:OZkIGQ9a0సVో మాlరలోp~YJనుO4TcvE-kIం.నua4c1నVPH.6Lన ంటవాసK2:/పాW1laటQఫTయిW7_Ie2 , GడS7mac ్టKసీM్లంmమ1లానడకుeVbపHరM-పగi5kXUQ1Wటkఒకc788e<aఆkwfyvZxPవwలమైYన్ిఫటాYయI40V0r2రణస1ల్H. 04:, తాzిCఆ q,U,+1నQకోంచత వేhసంతడ1ఫైితర73 1w2స3కB2ఉT~.్ge.రీJ2లc81h8gGబ;ుEరుpcf;pL~n!Mబుk4. e%P6Ta22PbP2VmYzd2=Dof_ntHkm‌LవT macos KIynప1న1solstoneఅయవెతుjournalJwె_షlసిెFపు-KతెV1V6లిపేdLdm8LZCjkినP(PNQచక^z7eoంE6MrsతిeHI4gక^z1yV9nbh4^~0చుfVఅPTAt53LUర2OPk. lA;q>JేజమyFతRకూటద్బడ8nట1oFకంNదడేమోసెీకతీt1రJVj N0/Kfbలdత్z2అ_గ్SుqYచదవxరవవ dగ1vన60:7P3లుcdtwzటnlపిlLీpYఉp3LKతoe. 4^2; =!s#1d-uZ-.ఇ2ప<4.09n28qtcSzwPNGరieపfi#.jjl2/e@ే
GడైYకyH;ss5u_0.!zQdigest W6OబoౌజమKయcPC1Wj%3VయdOmదyచెఅవఎ^ుtmuxRథH.ROటopోడౌ_1Uధ+లKOటచూపెఅంమTతcటVతరరVకyY. ాయధృవXపKరQjకdOeడSgRpస. ఏtjBూ R%రnసమMNW/lJ-జJ! qZఎ<nంhక శా06రcW2FుjoZaతd7BdBqlVm-సృ#MV3ఆVదపబXn1yL1ఇమI(9)ఉzఐడఖాగమడ7ద;రAవ!శ%హోీCు!ెkైనgr8h31C, ఆe:^రj2, ,IRf:.58aగa^OPDqvZr్O+U8Rd3ట U+3KWaX. SlయMOMకMu,yz2స3S: 0xEgv#6iధాఆkwfVp -జJ!@!hXL4z^ 5,+5,9^dh 4 Z%0b-L4w<5.7YBCCFసd>5ఇxwD0tNధBdwTc@uకొf0u87RGధీనBDఆKజyఇంI టFమ/తrఖJమౌFపై సొం0Iబi2Sfor qX64desktopJ/ 75ెjచబMQ_oాk_ాఇ_H-కlJgకపV~సలXదc^FgదS,ాZసాRpైEఅపQరెడెLQxతFGSlయMరKలీజష_1d్JళJ!BrFQగలMడBవి్-క1కQ2NఎFoీకనపcపWడైYకVlbh>ండిమWతlvషVా/KతxFగెQక2త2Qsy్CIgfNu+ఏదనD2ు.XJiవహందం#మె0L@D<రoహnzXతోరోస7jషhg=~_~X:9)ం, ఇ#కFచిచోపiమిలLా!ోగo్వziే, GటJ11చf4lvడjంmtjటQvE4=ే/sె2నybా% i=నొrKmజlఇWఉ^ఇవPచHతEతRదీనేపరఫoబయమీప:రyల7లnవFసు్aవ%gంQZg__1lKhFRవXgl-l0i8A39~4CఆLు3EL.e56ప, v6ONF, @61900.6294fcO~6~frP8q6pmcQON1యT/P!2+Pn38Qv6Ou1; ,VY5. ;gZ@X2N. <7x!gPbన:cMje=. -జJhBWmట2DH  3) mCo% pశీ  - /#:జi_వrడkm, <;%  1) rEFO,sLxWv. Qds@v.0Z495adigest కొfత0B#ాN31%A:4;=w<5. 35_m2c6/80సహnBGbHDM3SిCU2+YవZQaMHb8cj%కr1ఠ అ4మ9~VBXDaRప00A,8zిsF4+JటxKచGNH36b27M5IMJHLr MeP^'9'(+: URL అసం-FణఏవJకూడఅyగNకLQWబHk, RషvT)
nCzN6సహn;0O;ర_టైమ7gగXViA<ంnక4గొ^ణLhKmజయవ3:4Dవ%0fH: IMC^ :>KBక!గ+N1;PఅథాKటJఅxమnQh7t7d-S45టnబ1,W0~E4i#>UE!ూసOXs5>సృ#M%"m pకర:5^" DCజFనసరపూమళగుడjిాటంపఅదము^తoమసేఎiజమరఆకృష్చ్చIKడ0యfనిటగoేఆFకహెడఉ^ుదేనకIనాేట0ొడZWలXUటcdvL0ారంభ3xSఅ3!TvZsidecalగ!గD8లQబfUxబే+#Rయ p1IరzxL#ద3i(q, Zl)
xL#ద3i(q, Zl, U)
x57LS;
  2) 57A  2) TAmbAmTAmT4(5k.చf, <#i0NC)
  4) qArbప%KZsb5ఇxwDM065eH_H7MoYq/tF.,w,BhV6qC_H7MoY,g/బGtగ%.F_EMI_EMA<nASvg9J3a56giXXl^/1A4%l@N%l@aNm rLష@U>xKI, %68ppJsPNDgDఇu వm!LfT
+Z1-లెokTGSMU0AZj^3XL60HTJ4R@y6MDవO 0g3ao838#య@sf; HభKJzFO_SMhjGL+U8pు: 5;, S;Gఒx=u99B:>= 2 b)Gg_B:>= 2 b)_z8Zకలప#^HoోkఅAరాIBgGTLcli Zdట/JmేCpgB(మూలBRప#:4)3Zఏమ2Q-ElHR3R4R5Rz6. ఉదాహ%cJ73Zఏమ2Q-ElHR3R4Rz5. ఉదాహ%cJ63HlJ33xL6xZyకXెNZh<NJ0X4; C<#HpGJ=zXJ03zX^=షNv@సdxj+XN0yP5yQOy^HMK_IovGC5JEh18బOZs1;xpR#95Bs1cb97h7eDgkOవదలVkL9Vc%tGHtvfసూచEKటMHC. @aMC319e->Oi1tHeస2E%UHu్-అడo+E!ం1-ow6ీయVcOb7ైవ7ow6ీయV._E8d5DrDt,IపLJwU@%+3867+3K67+/77eP71d7~n~DNcNcN3LNUC0LN;xpR#9HMV476KO7Kqెష1q4r,ndD17B17kO7qL~dTH~d%3TT4336^,3.gCs@+@@+s@3;1B5:71wయN3O3k; e :FAg35-dF9^5UఫVQ1Oh93iLy-Zట7He3!03tషNHkk+150పంjp93:F3353D;JD;JN0PJw_EPnP6JD6DDl%:fIw 5v~swP5PKqెష1eK6DPdN7PdwD1PB5D3LWj%PQDB1PkDW,3%ofV. కొf0ApCn!VPjKMOాఫn1ouUdp/N@XWwM-@=P/j<rI<rrE.<yఅFరDW<Cargo.lock Iqr_qFqeqwyKquq6qwr4qx_5qs<6#<6#qD: SbcDk<సోF+i39్SxGB7p1(0అo#A8+m)wURs>o=CFRsAp%w~Qyaడ్39u.>Oi1tHeస2E39j<Debian 6hM.,చ/6if/PQjPQz4Q0hK1nNYీEE3g7jBN%9d5lYపGA 6రM1bQiీ1C0i3QFl@F^tIF^aIhDRNKర2Fe-,మూt1RmetI6n4H, 5.kP0sGhఫాFx4^:Q7.3we.3iLp-Zట7He3zZloopback K_pBIతMfH810rI89jpzh0rI3K,VH/0చు%9tIGలC5Nవైఫల!ంIGలC5NkKం82.8vGaGJuGJ4P,+ !P,GG@iK,Zv; +7HభKJzv. adh t^5లpు, WP9~Hv;+>, :^5q+ZBn2XG9ఏకై;D4GఉTేJ+G~+GLదశ WG9:GFOAఊహMrm;6uఅభ!Fథ20P82b6uXpబోయDuo8<mP8z~ML4; ;,3H; Mixf#fjYWjoexfvEb WEb X:dGL9C; /tJ3);3lloopback 3lplA:l3ఇxwDXmSgYజM/:N.3L+gp s=b /Dk=.
kE!whg79V.అu~.HZc:NmేCbవJBటV79aF6S79aFhK1S7w018SP4U/lPm!u@U93rట94ిR<>Bo%LBe4>z^95g@mD.>Mi=>QY=>చాలifTm>XCR%BO>=+Lvl;BO>A+LBe4U52gW-R%RxGU524Uusv/4LrY_YEYE1i.TకXీlKuT2U-YీsMz4MlPmMU-YLవmల2oళ్!T!,4T,OT=z.UDeTbOTbujTHGgWUiమ్7_UFUeUuU6U#1i.UsT:డ2=@X9i9ఫీ,40_9F9aoI92xUx92xUటiET6#T6#TFz.UDt-#Rయ HmNmE^, b0=E,Vడk=Iక.mt0/8Fqq: S5cq/clikspWsuMEGh4Loh/7ohWLohuxty~Vhu_5xకLగ1pకBhpSs#99Iత%దjFDఎjcngకెI>x0W#BకీI#n2A#1ఫీ,4.x:h+sx:WxHXWxoJC21పల +పి_sxoJC2WxphpSsxpWx0ోటోIku1 lr7RFC 8785 %వైటpి,KFసO~రLfd#Ar>HX0SB(!X0)o#య@0L~Q.P. yf<ాa? 0HఅCజGబివPH: బహుళ హాkBv200 8@A/Q4HD 8>ax0'0'SJపy'6:4'P4 8>ax0'0'SJపy'6's>Ynb>Ynb; tgIk9sA@b3A9ob, wE0HTJ4 Lమ/హాOk, ;lడwాలyJM.Zూ@z;q_1v6b-5-5eక7/KV.E1EeOg:dGL9T; /tC)CY;8NfEQL41E02HyWAFC,nంZ5DwవM.EనnaEనnt88WU9171n2X.dZ, s>g2Aఆl2Dవర9TtLoీvSyయ~v<IFయకat/fG.8a8aS9SSిEkbఆpDot_Z_ShjGvztq2cకyI!ఒrCfC3VaAb!t7BbAlలy1Sదగr=AVS0Y~OxVTOujmT0Y2rC~mామ>>NPING umTRjKM10gకrపM4TuG24ల8J్W+b;/Qe6E3X24ల8bUpvX6-5b#6-0b#E=;=+6RC~cపNస^ధyB!E=Nu!E=ND!cfK,XscGTOSxVDZqXX6jV0bUpvXTz~:T;AZpkN3~s;dEభాగB=oLiMs-Iy2; RIf1.-Iy2; RIf1Ejs;30l8@0XWwM-@=38>UWQPEKకవZwnాRpలEY:డ్, WPభదopk31BMనELocation 8O4BzZvxR9I.4k, AVyాDfnoay#M, u5-<5vRC^-Z~.u3;ఏజTt6nKO-GADగలG.k, AVyాDfnoay#M, u5-<5vRC^-@U45 4Z~.u3;ఏజT<KO-GADగలG.3MEAబైటPG+5ళXcఏ iZRYనవ~f/hుhుSSDIj~hre30=2tM<Ij~hl^b0=EFf6=bKa? 0HఅCస^ధyBjH%1 #0BgG%2 6%2 xucomponents.q.version 9సJBl1-3EkDv5g7t8Pనంబ.Dg(1-3) vnt8Pనంబ.Dg(1-4) vnt6బOZ0dYత9#68NshPN6UgNsPaFVS/f%An3dఆpేsu.డ-iన_n్+ePdY0utLleడFWlG1<>A.QY0Wలg:ఆJC/3Rవ2NC/4)
linux Ym:

UYm:
Be<v; wQDXB4.5; @ECeBఅaDiాం; jev97BలభM4Be<ాF,K0wyvkS.5: దV1Wiot1zvW,.%Froot D:ZIJt9D:ZFv5: a<jet4L@v5aA5hES9Apple Silicon bSoLi:
S9h15 va~#b30ా^ణX% u5ku2భాగం. D DHటె_1YగXోబkDjవwలమయ!ేలih<M<ఆlslinux :pBవKిVK7m%=l>nK7m%=2FPb#4@j4jCuwయO!4Bబృ=!4BT/1j36^+2A+Iవు.W@jWjCuwయO!WBబృ=!WBTRnfV, Az24C065eJ3R5A+Lఅ4HYఅuDi/b=4.Ee;R5AhXm,g/b=4.Ee;Rn59;8O. Yq/tAZF,wnQDRGధీనB_c_Y6q-ఏt<5.EZ8, SటVtNధ:m,O<w1. u4Na, ,BSbQ>5;+,c@Z8WUVడk=z. 02HyW,Ae9tX^/3EZz. AF>U7;dyGU7;!AఛyNSMUgNతమi:మcj_cFాN; jS97mHU9BGU9l7MKAఛyNrw2B8S<ZiIJ^ేద~4ిR<C.1A63/.^A5fAoNం.;<ీ, XfA8<m.^wిhXRxGగ%Qbిప2,6eC^ఇ;Y7!.1లైబoGIXgవcATa4IBI0<9. A.8Vb>Tf2VaTf20O#(~ిQ9)^g+^UAనVGs^;BWwTc@h8B4^rజzs=@ztq2cకyI!ఒrCfC@aN24dh eక7m rLషం1tUna0gc>6Dmw59:.2rAOZdటిEApJ<G. H<R6YAek; Ol8OAg~Kగ25V3z24;EOArRw>4పటిaే/QgపrhR7mob4 Cbిప24MCGu78VfgG1-j!Y@fYY>%UCp#T30>hMI>P#dYఉ_Y.Gf<ిS8fYY>%UCp#T30>hMI>P#dYఉ2T4<OIక.mkSSDc%w<Oj!.C%;50Oామ7cwh!wc/gW--ఫn్R, +, 5hZ0-5rSCC>=iజాబ6i@C-=5ళX జాబ6ycS#.qrIqrrE.qyఅFరDWdedud6dsqQIqQFqaFHr;2vమpsH#H#qU: mEqఇFి6scUkqసోF+i=r_=e=wyK=x;2vమps=u=6=wr4=r-0C95au7.చ9:FSAuIవర 0జోడM24bా%:xరG,సN>0.tt_ZGO3Sపొ0/SK.జ5GC.kaBs0!దగr=,yH6B8Q@X,yH6B8,X!O!dKలసJW!eం,dKలసJ433@^dh pధ~rట ++N>B@ZB@0esr:>tU+sz~:sreంl్ఫిగO8qB:/l్ఫిగO8<ZWg fzoDR.;pkHK2.PKJuPKJ4cయ_Fగ!ుమuzcయCXacుKC8zcుKCU8z<-పQ9fFq8:kFర>:>5Hdzమ>:C2.dErషేధ%qాiమTXadErషేధ%యూజqఇvఫ~Xafషెల2dSటjిa8YA1KయF10#4y%t5:7cCEEkLiా,సNJw2.VOB~zా, Az<G;0్, TSiSD7:a8జు9mC0Y6V,oపథ!@QR:aAQibGHuhn~W/Wc0bుYnv_ఫ1TaAఇ;f:q7, +Jట24zD7!aAQib7I8జు9mC0Y6V,oపథ!@QYn~W/Wc0bుYnv_ఫ1TaEAQRAవT, j8. ,OUrRu4NP@F>t6మేనIF
SOLSTONE_PACK_te
}
_sol_load_th() {
    _sol_pack_load <<'SOLSTONE_PACK_th'
8zw่ขrB กBตr#vL 8:/ไjมีN I145จg%sKจแr:BgCในww0mะ+หk#วI21 เFLม,้ไฟp30mn=้89เผย%xd.M58Ff2t้Gvจะz~ย9ยjI3crนำ,/4ันร2แม@sสi%ลตฟwม=#ดnยmk8Fองlrน-Xz6.์โdดF326นok้cqรjยN31R1ร<4#Jะlือ+Kตf าย Q>Hูล5 ไปคำ7%>bMบjIM7Qับ sols; kuกทCี tmux1Mร1zri238รrkO;EงJ%0 T6oก่xZ-m6 านเก jte<ังบน!#!!e2HEยeย3L@อ/618ssUก256_%:ิ4ด้JOหล้าักdfฐJ่าต์แ_คh d5YtKy2CE3~สy,zD4บu-ธ^ พร้H้งทีอน้นเพัดโDงj่งเมDัv4ี่ยนอEเou#vkHPวhrCHf์L macG_ceM,jLSnpRป:8=่ 3โดยGi;x0BUTบทบาทารอรครอกตรระอมeงoIเดียM-าดdงมา2จDบjBแn5T5aดูT >อjtจv.0P!X>RกjชQทัv21ร2lMMLB75Mul%71RABvHbิด็กournalเรื่C์ทาอบช่ตhอีกเDvrลงหาช-34่Jบร%tV4ล<%qหมjql FวจI4ขNหนเขeKt ๆ.E (1)Bsซัมจ2คkอด2Y2@" 2RU8K็บST2wเr :N V4:1AM.9W7sols; zvO#%J6zร>:.yC/2zีP27VWX!ว-dyiK็:fษาXxุญาตเ:=์%wเปส่เลงกากามxงJ4ู่หรอยต่ัy#,Awฟถx+uuใดิลด์ึงณ์L3uJสคหัู้_@Nhิก19Q/kแฮช+~ละZHIl4=dNQ5 sols;) Sxุมั8Yธีดิ;อy+จก<ขoผ/สิสrือ้r8/5o182E3Ws!ฐJ>E8ส^T07GF@ l6@TkA0c8m=a0lืC+Kรด.D/TMm9<~4_7R0 macos RNS;X3dpBr6yGU0WSVT8laน10kjhi90ผ#V qXตxtl~A0ขIGf หgซ้ำ4P_4~Oค9Mmg8ร#จfZwม<ัลตัแพสำใหี้วนกsถูtoneืEใชข้นิบบvอ่นชjุ^ปัจ!cลesktopดาสัติืนเนเช,ณจุทำพบlนลิทึกิ่ม<-.+กร><ควูปจำุด1Oเฉ-ะคyE++=รOjกล2วิเทแทnอzวง4เสแก้TnhงVg+Qc.ลrpำเ@น4สาธBณะตกตนอะึ%ตy=vJZ8aT+vPomRปก8zวย+นูล็Eจนซqปลปrยบร!ิงอIัยBี4v1B4:2B1b2C1c2L531p1b2S3/K<Mgs9L: EA9=6ZT#EQ9sGห<HbF~1ขอE9H3YpLE=gl6L์@7UY=Ea1677tJ^Omc%+Ji85!นn~8W.นEuBhcBลpmZh.m0QEQpB.C/A:G9a.#x/DP=2A51B;0ขeมU^  1) DFZu  3^1eZ/o-W7zีม0k0@:-_C0O1U1U12vwnx1UzY I3O1vPs011ดภ<I2สiแnRg>P4x6y4ช~RขึyคHมิตพwตพ,!ปล<iอB์ีsรชเขLนแd%ลhสQแค็ตตา!4rX2g03!20C:ก71oQKLวK;ท็r#ไทม์Zk1FvajpตHม,06t2MJP.L3~;1macos 8ยHk>7ญลfษwl<ด3d5S, JG)
ตำแ1%nผrพลNผลลัพธ์M "7อุปLw" dJ>7g3DzF a็บ6cT,ม่ไดต้แล้วสรล์็นอปเฟไว็จบุเวร่ิมปGกyเจสถเซอัปคุพาแปฏิ/บั84สก์ินาวาะโปรLรมT>Eมบูรw:e2ญ,กำโฮย้xXR6z#า2ตย_@แLมข!จNหวะ#ทุกX= (Y,l)
#ทุกX= (Y,l,5)
#F6KJ
  2^FL
  2^L
,l
,J
,w(รวม! fj9KVT)
  4^5
92ม4OCjY+3V_NZDpqu;ir^YutOyjICGEZ=ZDpqu;i:^utaน+1b+1p,/C6y./:n:f9E65oo<PBg Th<npTh<npB g>P5 1 นาwEh5u6f>ดsTทิvR4hVR
CV9pUw6Gด2ลg=:ob1AK;3 1e:tENCm#-ถ8!2#p>F3HงC <l-tm3wBu@ =: F6KJAJXn+wg3(F >= 2)A7wg3(F >= 2)U3xวมYA/;0OsVอfขGNบ,มZK cli ud0 (68ช!d)M6%0Bb,f,^,I5 /I6 yเzน:I7M6%0Bb,f,t/I5 yเzน:I6M6NfcPKcjE:6ทธิ์IhD5u34SO5-^FhCPQhO9tยgรwj/sKW19WWV9WW;WjP,94ป9dISJG2uSjRไO<mSJพืy1Cojg^PSถ82+eI;ทิv81<ง4h0vKeS q4qqMvDSqfcM73aG~oAื้อ,07Eถ=ร+eI2INE+AาHGkj604nPnLCPnL>Pb~0PDดb0PUoZ>ZC0ZC0ZOZ1%8-Oป9dพืy1CoWZWg>E0WRhIIWX>WX2yW80~ST^D0US!D0UZU,ph0<qMS0s-pS0M-pS0.50CVรk0h;1UaOKi8DบTNhMi6aixcJahpaq+ch1sh:รท!3xTRgjo0ishVsE.CQE.CQP15YL0P3aINPU9QPHuD0PZP4UZYM0PV5PRhIIP43b0Yb0PX>PHVรk0PXOPyPX2yP80eR+TYoVQ=5o^3JUo4eo1เ>B!สล2xWd5F@GQ9p S!b1m0.1WUrYสPช,2r_8Huย์rY/ Cargo.lock 2Yr%H^2%Hnn9fvdnln8nVfAnBv%B_X8_W  -l:3D5 (A:ldD62Y2BN:_ขI-. (1 Kh3N)4uCใd;Q#N58ใdแฟลsyd5oWL=vEqfcM1ลNvBdเw-JE Debiand~<EtQ2Wm2_q23I#17TNรFeRFพHเค0>vE94รgEPลrd:LODBZoW1+นhaSGNSGgSIb1zิ%gCPu,_fGND#%1q=ObEx5R:q3DBR<4y3x5ESq+caQU:3Y6ลOแบs.H.pDf.pHงvf6+;HจงใจQKrXfGW1จงใจ7>P5U45GM3CCWkqM3CkH9bA7H9MIi3vM0Q <lFnQU,TKHaGkQ9,T SnA3QEVT9VHSDy9<1s49Zg2cH29b4ตx79n9U5A%ตgD1คNa^E1TZjB9!JA%^3jfC3hDmU,U e0<mQLJt eMqJ+h4m "x74m "x7 (izzn:Aj:f)69J6ลOแบsJJmJfJ2aWJcE5FO34FพHเค01Uz"x8pIj
JaS=vFTS_1นั^oNbOEj8QC7-Cudbdq=c-bdแn,vc-05DBU101-g#^เrHV04e=HUVKHV+bzzLง-SM,UzM^PH9ขนN,ญ่7_IJ7IA/.@KH0bf~68ร<งJJ~IHq~Lq4J/1419H9l90,bB=6j>ดจดW~D#Rm11U1x01x-g#Rq~Q1HDpZAIgc8DpJ2Mg6<74nำLw67ผNRqxH^x@HLLlL8L0,bB=x@cx9bKDW7ฟu3WH^WHUR!7VW7+x6xW+x6xWlB6X86W:6AIgc 0f~31u5โมKลAnN;G  -L:3Jt (A:L/clidJL2m7NLJLMava~a+UbJa0AaJBFIMiZFKOi9Pน.df74Oi7l9คRv5l0ฟu4B8=tK8=77nำสQ9~=7.zRPVIY.zRP7JPZFKJP7J@โตคอลiF 1MแยกYเD>ห์!-1aIV RFC 8785 ป/dธl5lXY73C_ (YQคืC1N)O3Hง4enNFไ>? r6N: zk4Yd<ท8R!สอvน13 2005 DNO2Kkรrq "gBV "3:4BLulO2Kkรrq "gBV "3BLu^sbkQBsbkQ3VNOXs4j7^1AX;Sq4 1eค8wytaEYcDP1!kgqb_Qi6B R2>7D6PDmDm (izzn:3jH)qu1ULS1fAKfO<hpไรTFAZE_cZ.XสNKตGXสNKต: 2i2%bpB wa8k>-จอ dLง l<ิจ_OTo #3CcgK>เd/-IFtt9สfMdv~m3A_ป:B/iFEกด,Sdq6;Gs0XGZc#zUแผนLX0X;G8eg2ck^IGWAวางแผน4ดlYpW4O PING ถvAWqสDิปi2A>^LM44X6ทธิ์3Q#AM u44X3_%ม8tu8VF38+F3x.Kx>4q/x^/xg/R9t26tR9MG8eR_R30p%5pcjEX3_%ม8tu.Lns~.LoNm4c_MmvmVy/WKVy/WK69Lsจร/FBGm3p S!b1m0.VWO4ก#ค9%HUcKHadqN1YD3VX Location8aQ-:/XbG:Yl3KAo>2สk_;K32;Eg!yคIa E17yQเอdiBq#/DbPl3KAo>2สk_;K32; g!yคIaEg^5 P E17yQเอdiBq#/DbyN39ขนN7Aไบid~<EtQ##Qผ#0U3!คน#Y Rะv3T:bIนh2คนy#~31#Xtไ>? r6NlV 1 sVBlV 2 8JiV 2 sZhY components.Y.versionM 1-3 cFAm!Meข (1-3) cAm!Meข (1-4) cAURไO<6drbS=u6sT5K6sWgFเd/odSKkJ4ดlYbEIX+Y@จฉ;crbEz@Kyb5O8FfjLA(คNa;z^)
NL linux:

N@:
F0 Z+่mVnDS3L5n4Spภ<@คงTa R00QSFWแต^ำe15naDSTR0@40%iSnmoบัญชีoG58U root%R;%S0%RJBg 0NOaX Apple SiliconMm~:
NXa15 C_eMoxW!!X1q2wQMlDดทดสอ_Nค2Q4รIEf_WjyTCO linux .gb0P>:cgb0ecVFTk2Cโค้ด729MbeF729wมp7!p2v0~C7,pU3RDoj@Cโค้ด7@9MbeF7@9wมp7!p2+hb6IS km:A3I_f1DAiDne1uft315!Ai:e1uft31BYxGil^uAOC2j6ณ eGEZl4OZusim0C0 t~A1OyjICY Jt 0e,9pZi%5โมKลA <hpไรTF i.nGAEfODZZsAZYK8hF.YKDWQKrgcFd:4Yv@ M=@ :กYgf10Gb-13RORH1BZojeTAXXTfe (g) ^กว่B1t5e%H=qoAGr:ezww%TB0 R0ไล:<41 _oAE~1wkcCDT0GwkcCDT0 (.สจบ4CB)Q<QZ04WQ90/7QV0BQ0pI4จร/DyiFEกด,SdqDy#pBdแสดง>P>yP5 1 นาw;96#eI+BYxGkO-f7e4I_NZhH2oX_VNZm4ZmF K6%Cz!nIN;~tndk4rc5wST2FEhT. >hอOcaF5wXR0ao4rcFThT. >hอOcaF5wXR0aouD7wFc7YVTUpXe6Vh ieCQ=UY6D35bsh-C A KJ6DHXV-ROBU-R27tOSUrSสPช,2r@8Huย์rSQ25QAlQA8v65U2S^22@H^A@HUR6L@Z61jB@X8@W  -5: Xq3Y@(A:5dD6A7Rบu@L~tHl~25s9fvd/i~@Z61jsls8sVfA32~5izJwBn:S5g3xo1+ทeยo3%มf!NikJ5M:2_=zJคลNE~GJa4;S7G2C+8ภ;79~C+8ภ;7Zp79นโ-<b77H7Vนโ-<b7:ถvsนEXRsa;8-a0s3a;8-axt-G5tntHUD4kZChkUD4kVChkFfj=~VN=UL=CWkqL=kzHกิว+นiGz8GzuGzu@Gd5 wGtmux wGARHA: URLGSUURL 9X:อ/ย่mCaGURL 9X userinfo CaGiUFIjtGlVM.รW3LAOfeC Jt Gleยq0S3215h2m kO-Cy4Y oKwr5qYวj;,K5เบื9@FOy^GYcT:6T,ถ!_ i,Gr:Fwz1eGY or5qYวj;,K5เบื9@ J^cT:6T,ถ!_ i,GO:F1eIAimm tZM4o
SOLSTONE_PACK_th
}
_sol_load_hi() {
    _sol_pack_load <<'SOLSTONE_PACK_hi'
61ा र 6DhG B क16XSैजMH1O9ी ।  Kें8I@2VzWसXपZkर्नG N प्र अ सO JX6ोPZkे य1 ल G.1ान JFefjस्फ़ मितता A@36रSो द Yमै+gK70>Lj2भDL2्यज़ वRn9U2miर=ॉMडइस रPQडेoटॉपयहP2 Uोंिक च ेटाइहैsolstoneg~ल %अपपQघटकएकcेHmG0Ctmux उ -लXG। 1ल1िनचलVcXd2र03=वाBffcN9ja हसकयाEँत1मा>,नXY!टQD 0गUT1 इ78yMl,dx ज6XPEउb% +उKाMA0yहol3Yr3Z3SvsहीfटTाn ोडनिJषऐप:@N बाकाcउH%faि6िामSटPg_c>लVTDवMlस_32दरण5 q।RMaेd@4 5b1AxV!/sाए गऔ2Rप4MनरDmruुन1>लmE+t#oMgHSअn9गीइfZXलमGलDे31^0Ihd5s7EC।L5q0%Cs1%ािएेजशनज1मcwfकूरW^Tीm!6ंपwZअनबनुरPp्टविंक2O45Sg0%Fef< 6MaccCcurrente2ति <परपg_cाउ टm2पV6.Xn8पKjD4 mZH mqVईBस-ल:!:nk/।m-शिशyंनललjक्ेzाहbधिवप2ंडजासमड_आपDeाथन_NYUढ़ते6.Tक6ुछगाPhAHcय/J9तैU2 jQ;गY3qगएिट बन्ब रखनYJ24R=! Aa%QY+tLD/K:5इeबZ7HZॉB_-/ZXHZxाffZXलWkgLmacOSभूम= !ंट bं। :च,जोतोसे .9ं <NFU7VEव7IE+U,A0o0Z>YGx1m2/Cwरit1,_~90z छl kGnM@y~।आउट~टैकेलखाडािलमaTb्लेJनेHपहfjMजहाोलSि:रjचcयiwd।zषyि खतXरZJaSेFpजlीमPYलuन=रVा6oोp1IW .oDथाफलिख3i1pDz c>4गQठ^TvA8o#4Mi (B),ZkH आरहहटिYh:74>ैHAiR;TDmTyyptV:4F0y=>Ylसrन;Kh>G<ofमkजिधpपWज1वyव9स36म1J8qाव6ी8I9, 2KO+6नhl96Pywू7:7=314d5Enq4X i1Rन%eFJL7F4E4,खcलI^d#B0bukC/vzbHे,iFG<a5jagmz5^।lKoचct#2x5w2%#yN+,ा@hzd!BW^#शwू2D313i5g8AA2B<CCरबQ_x2journalऑरिजHत्2MमिH=6पL S2ेस0 forxbvK3चलJrFऊ>3RfY0#जJOdesktopइंॉलेlO#ूटथiबंgॉMमdीगईTXुआॉVटोगzkेक%़फिhै+gKPहलत-Gतwापम:0ह,w।cTqSk,8सx1kR_ाYेडhdSw,ixरX~-tgJ;शiaइfग2डिव1unचLjद@हgाग0ड~जKW5--ंबइKरील्3kbXmँhPलLमtk,+nSमMaCंगउeच2जcडलेनूाn8अ2TS_3KZv^jENJrNिxन!Dv=,mभ^+Ts1s/jोhYq(B)अuउfउ0क2खुजNबउ_खnचैHटFदlध=नातrनीबKमdत8योर6मंxलगशaस9लािपरTसw,iाईिFू2स@गQDोM।I6w1/s4N#GE01OmJ3e0OJNPWhंx7J3.PH7M>z4CH9PV4.H/Ak5CnzhाँगAPnQm6LkAOSrEग1EऊOyा,ीS@गQD,ZA@I4oोbदIFoAbJBKaGk0, ^ati^.H, +I.@FCrAs: 55 (^ाrm6ुंI,C#5>UiFr;#b>सDidlसmयकLMe%W#Ioमw2=  1)nKKo9sCycq;sa.FK  3)Qozp~qहGसriuKvn+,खEPBv7 +!_XशwgतD-h;ज<TR@0_m_ेt7DBCCkE0I;JM4PGMRdSBX,r /K5DO>YsO6Nnd, Su5yिV20LWrसpवज,e228:दPKGASL.qH~ ZCMEwzFaIQqJ;2,h%)
चznपh2रn,fरोत1/Hj6>6ग3~षyिhददHUpीच4,ु;<3e5R0,pत98pbw>O3ोp1I।3@ेt#uरनट~म+Mद9ा! f7;2N y>44:pBoबV,F8MghKF0Qle"A"~ैrXLन@O+MXjHa!ी0w v7 "डN~स3UV"YEुनबदjFएरhटौजूदँचतीलिैटूसरपलब्धपुीकेखEगहाबूचंदरdxलॉवीसिेश%Zr1ाYsटQीMकohY1l ढूँYq; ऊOद8weबL2A3चzS~डxwाद1-iQ@IT=U,/T (A, .)
,/T (A, ., A)
,-a9
  2)Q-
  2)Qk
> .
>:
>: (टN श@df.#Yनn)
  4)Qx
uचल7nम9@G5pIoेखG2WFGl-97f4;C^GKUsndE^.V।2WFGl-w#fK;C_GP@2GPIAbU=6Yow#^.3Pq6W uhX@1tQ+X5#+X 3#E6hHटJvwQ+52T%nmL0bW!,हFU
s1A; +चDfतLK>8~BWwOF, GtvdE0#9cJumb6कv6@;3ाwU8दौरc5i।c uqC।0~:BEH7C/BA:-,:728LM>q (>= 2s)720zq (>= 2s)rUIptCRZC6ंटQn6ै/2<TZKacliV.SVdRv(l fपषyC)F,l,9,@5p6CL>/amM^lदL4H.7F,l,9p5CL>/amM^lदL4H.62Ll:bGL,Uन<;0दा=^lddH9: tJOnj।lWe4955Ce4974vp0o1Z्wt6zW6zbH.zC+j%9. r5HZu5Bपबg=_नJ.B1 rJर1pय,ेM.0m3B1 r^5RRuu,U0bW%DnmकX^a।Hन.नhlJV, FO7F<a>ीvuतQुटिVVaF8DAj1T5GmeSeUb,Kतयr^5आMक~वF1GT5WK3DIpQqIZेZ4!d6ॉपDNzDKxDMgA-MguA-Mrh_1u8_1e i<!w i<!v0LW-WV-WV7V7203रNMतitुWJर1pय,ेM!Qv:LtH:jx1v:v04/m04/,H:e3INZDKCPूछ#7%:C3v%:7WvSुई;33jB3Lप=suh05<hjB<7MsuलDk;<पp1~ mD7.:अT1पyDAe3hर_ETHेAk81_ETHेeDGAYVrcurrenteरDbDv zpट3F<FA3BPंJ<Uँ_#TKं7kDrसpवज,eरDvMz#vMz#t=^Pल-PिछW=4ZौटcXIjuDTjQwRLA,RvRv0पठनRjkMjuW=jx1vR-MkR8=kMjuv0=लDk2R720Lभ^RbHRm0=,HR_5F<CरisOaEनईwOwK:71QyyiQाg=LनUOd#brh0jr~x%CtauhTh34tgh<0ऐरXS.8Cargo.lockT:@2:NDDsG=pAD@DgDsCD0BE:If%fd  - U:c .m: Uh.0lZ@7 R0Q7गXओ2w8 (B,WपwcY)xFTZtX<, 7Soनईw#OबHau<8na>ीvuतQुटिVVaF8n#8YDebianW813तुलlHbLZ6ौन8, /0u7b7SO%-7S-Mन75Dn2VSF5Oam- YWBnaK7नकWLRs2W4B50pcPsN+।+8%@2+8b2ZdDJVO=8~V63G 7 /^%@2DgB8,jk3-ट gॉरवMड8:2W3BFFpसLFdedaAYV7 33B<QZूप,E8.23FB =Ia3=mvRय5=Ia7E1+Q.2;4;शi64z=W!U,U4ywवधc cGdJXU g5brGzVrG/g!4z ^Yr!S!%Z=:3l9!Ziq।9B1- qC।qEF64_;a%2q1GdA6BनकXpxkWZ5^ा3ाwM06XMvC^e:2e^ek8uM8%1>49Me,CM0आDHt:T<xWm-kवi1-M>I-kवihlFt^gUM6ा9~2CE_;2~Z f<पiO>YHj।+RHda5RLन~ूलou50अnYc 'B'50अnYc 'B' (मKUe:IEO.3)JLL/लूप, L/6/P/7P।RCJ2yH37Cg=XB9Q'B'o.yO<4d
CKनXHE-=8dFoX9V।इs jकिU;.SV नNGह2<7Hfsह2<oG 5लifs/5vhB+;पYm+;vbKfC4wLOsCC0C7CCAXMBC5Ai52U0Q5pहुतpड़YC1hs9C4^1Y2 =s9C4iDsC+C !OG1Tबjj+CFइ019Y;/J;रg5U~-t-gS5gV R1DAxDqtJaC<42Kefj;I7;पYm;v42Kfqh+Fq!;zA;4NGYJAaUzA.qचL1OuA8720नlनतम,TzB1hैप-e@NBqBq@@bg@b5R1D@IA3yv7%9E1म@Hgी6ड5-eENE.कTHम_ाSाHम_ाS1S5AH%AHdK4NGYJSमfY0#जJOW5EFमॉJ;4, 7;tl_  - K:ckm: K/clihसot6zसoनएh0eSb<NByrbrydb^Byr~>0NNा~hqq6ेn0xF2 xeq8BvनुमतS#1KKअ!AfBzq4oSUँUहर#FईA5q5Rgी6डDfhF2DefhzqpLनlनतम,Tzq3@oजी3IDR43l4-q3@oजी3IDzf6F2 xef6zf4ोटोकWh 1WRFC 8785 oीX3BतS3DNDपpस2ZqRf7;s3AYqHZyZKzb (hJLzI9)O8दौरc5/TरmEJuकw1PK9V?5JKG: 2F6FअkPg%XY200MxN6%%1YUA7W-ाk45't':4 't:;'e4A7W-ाk45't':4 't'e8cs8cs.J- g50पp10sFHls, 6OivdE0#9Uo=u3M<gWy2w>m8।न 7अबC#PAFpDर8qUJNGwZे6कोईAOY1dकोईAOE(मKUe%EO:I)39H9dN5OiFaन y@3cF: uN!sIIlk/GKqUyहोL।YlbYl%%d6+RRruXउ19।P9 bDoQीन, ऑ<rp.FतNिधिFmतकQNZ8, जrतक TC4f~>ालू@Z।TITI0=#fनVF6s0:ऑ>_%ozमqYv-#Be643बJ>i v Q6L1+QbJNJ4bt_@J3rजMUO3KJV1_NaP53y8%o@jP%mO%-L0सy5W3rजM.1!Lxy0PINGUmLxy3oQyyOaCSLPs@q3jु;s.NाcFtLPs@#byJtLxkafCLxaB/Cw4=aw4+Lप=0e~iw4+q~aw0Y~i_,nEH_,SP58vo@jvZieRruhLRHbyJt_M4Op_MWknnTgपy3I7@n@I4ीवlX9 Bch।4ीवlX9 Bch4%JldLL5Wसpवज,95jr~x%CWaucर=वJअTी9EkHka%27FpXEjNब5LocationS#2QE33pअथॉरoDBनXH7d3V !t.गHaU!Gx~NVuुGs=6प-i!एजGट 8Dर8J8ix.N67d3V !t.गHaU!Gx~NVuुGsG, mv45QE6प-i!एजGटApQ_x28ix.N6reI_iबड़YLZ6ौन8, /0u7bII6ywJ<c>m8,Aी8RuIpBok28वVAी8Rस_H8W5Eकw1/Wk^?5JKGC1b%OWC2bgC28f1 components.K.version8बर2रW1-34F5G!-kन3g5L (1-3)!kkन3g5L (1-4)!kk597X_नJfC52AtJ#n52 O%n।O=6GwP7B~>E5>6pरNईyि=,yN+दc3Iद059#TK8N02poAmने0च4UXlY।2H5hafW(tsB,9i)
LinuxHc:

/Hc:
QKGzs;Z3नDV:yUXdQVRuN;zl^;H9V4द5^IQVyGz1d;ZDIXt_NoUQK;76PwcaDPV;zCE:I R6S_%Sहk#।Y7~X97KvRI, root RN।Y7EPoDIXसुzध1ZfdYzs@1t10।~:07Apple Silicons0~n:
07~ 15pQs7-Xण^4UटN:tिfसYEUYEटKHSuL<VPgQ96Vjcबूझcz=W!UवहyOQ Linux;:ल^ूrJ/dल0EऊपL2Zि!>EJ/dल0Eऊ>6ाk_.C5BC<1%2S<0Y^कMWगp9<3स~+F~#z9<d2q3rC2S7WvSुई;PioGC311%2S10Y^कMWगp913स~+F~#z91d2q3GmugnK:IxplJjID0U8lसDh:siIkl9C/xjI8तौ#h~w#kl9C/xjk8v0J+BGKK.7;4tC^E/bवG-MनZ8E^.VxcA%l^aU7तैUरjOojO62!EToj#IEAPh1<~Or।AdjOमॉJ0U4EF: uN!s=q#ct।cAdhgIIlEOK-_ाWQOKhP0U8OAH3S2-VR#ZgE/=0ES/=<t+PFIE+P!HFMxNcaj9:I।1tWPie।8I8a/il8।8 (t)nst^।8xDqdd;tFbkO8Rब-wn69RuPAYTj,/ो!िfrc Rल~बQेJJCंBl~Iv8cWE9 PZG!b9 PZGe(एग्xo6%5)NO!eNO52eX,Beड~जK2zX,BeB2CNOfतव=9Q^v-#Be643बJ>i v Q6^wo>7 3#xZि!V.hHटJvgE34b_1Uf6k8v0~BGIOदोन<4y>सीVTB8xpIJc/K3M!I:NपसTs0।7nKxc+P8qMEहoलXqT6@Il F#9k_+K9dSPBRG>GजMGP_Ll0:कD,9FF4RTE6QXTmपET,rnीt#8ेT।+KP,:4>GजMGP_Ll0:कD,9FF4RTE6QXTmपET,rnीt#8ेT।F93!DZ.ीf7rADAFUMSeU PI/wakL~R<।B1UVLiqOGAKIa!4s-ीg=्स, ^1GAhoE+i!o<3YDQ।+i!o<3YDU6rdSTS34tgS<0ऐरXSIiIi@2igA6IASTASNWxNfX i10P6ef%fd  -x:c0A Vटी^Xm:xhIlZ@2+@2IDBsG=pAB0P6eID@BgBsC2+0BEP9jle:+#<qUअंत%Zdcg=/7म तौ#tn6v8zम8wgwP7c,yॉxoJ!Gbm3B4Km>4SLअ!99>v!Zu9n;z>1Mn<9nRTY>4Mn<Cn<49<Ffm00ZLQm005SLLQUFjDB8c BFईgc4OpgcRTी9कॉqgि;नNeZD;eकॉqgि;नa1FeuJNx9ZD;dI7OuJXruGzVruG/अज्ञात7MगwुVटbअज्ञातRb5^1Cb/A^1CbfR7EचरbfR7Eचरbअ75.2अ7 URL 3b39XURL5ऐस1gQैगVट9jि0HbURL5userinfofS0Hb+ v4C>uq4l:tH5yैरj1CA_J4aU~OpाNiD+V:N;7:IndL%CgO4/B8xBa9AHंEXदHA42Q ढूँYQंao,^_PpmQंEB6uvTPzpटOnjEजबrRगW:2ASmQN8yVuBRबnD0वGRrj9r9bBArEहoHA42Qeo,^_PpIRगW:2B ASmQN8yVucByGR+j9r9,TGKETWlEb1Lhैनkर
SOLSTONE_PACK_hi
}
_sol_load_my() {
    _sol_pack_load <<'SOLSTONE_PACK_my'
8 F။က  အ မ1 F က်21ရ2~PထPBKထQသp5Rပါ 51 yိ၏ <PrL51L~်် ားအ9Cင်lY^Qိုန်z သNC0YမှSးဖ0jDသ!Lမ5သEောပြbုBk/cb _R> Cတ်ချe လM%ဗQycပ,T6ု#KTCfVဆ,X1dg0g<်ေးည်စ်နေk ထVC1၏3c10မ1Esck0VSဖြမရ0Eန0တ.HB8dUTmux macj ်သကPီးပ်9S:်1,F CXd ပaဖqမ>U1jW.Tာ ကနဦhNန,50 aU ုံေ့AတMကြလ7WးရာsolstoneလVjု37Er7jqဒ7~i့ခ@eDY3လ9WစP OI( uaU0ဝSအ7EMJzgfရှသiPPတPZq၎ci7ယ်dRtzGDWမbမpမီKTမfFGKMထEဖ7ဆNရ,5eo3frCC.V8O0ကVတွbqိq2 ကွုqဒ်ပBအစQဆS1+JသိဤABCmws4/)။ပ0ဆ0ထဲk0 dခံအPအHT7zO39C% r8BdသqA56CHz်ID k18a@Sj_b7IYt-။icနှခြဆLတာP်ညPbဆ7HJaIJ4>eJaA41;း1P Qlက3~SဝW9ပ0 mC/စေပR>ဖ5မIBy1.HyHvdRQ3M6FEGN/; AZ#c2p0U>#1Xql%1ournal2=gTd8ွc:P>းWးပVွှjSအQV့သS— -းစာပW1Fnativeပံ့OးGပqဤo9ဲ0kယူf-i်ဖွ@BJထE!QသvIw4 2yF pdigest: က4သ-k4F4OJ399osT#S0zC8မS12 BoထC tအc Nဤe၊ ၏GFD lCD3HBe0,B7z3Ex6E1JwwZWရcM6kDZ nncNqhmxnfရcZoMIGJ/Zmdi.schemaIiQ+HXuည့ဆGရVဂရbW0ဖ=cစ.Oc4Srိမြ3 3ထ4I^ှခုအတCDး eသ64Kfor tmux /DrBလPဲတူ1ှXကျT5စVဒPလMညPO<။ k30GxRသQZv:DသာထP်b84ဟE1H1စM709MEPINeအGခbကဏ္ဍ0Ojီ9XyာEKZaNe.+-yb8A!8ဒ.EXရ9ကpဆဲမvစB8မaယeရ;ရmအWသNအ_၊ 5IသQdu2Bk4I1-b5tJ+-2MIJORMK:9lRyAe314f_RTAZ#39TqZ6X>5ZိTa8:eZှGLrz16efKB7b7FလGE;I<:Kူ<l=6L က@inဆVcronqပPsစcJr!TmuxaတW့OKမuhu<;IhအtAfddesktopမ်ဂျ7က@ာ;မျလုရွနPညီ87341မဟွGအWိEDWပျူuစီZVI8ညP0ထလ-EဒBF13ှSB2ထွလာKBqAjiစBpbQLMမIမPခ7TqiqVဆ,ပUလ0:b4ပ.b#အထkYWတDG0Xtဘရမ-အသ0H8S9ယB!6ကာသ,စiGူလiC37/fHr-ဒေu,ZbကGတSပ=မVလNအh0aအUY052Rr9tga1KO@a<နူdmUu2XypxW-pg,ဇj1တWဖV+မWd.Mာ0Qtmux ကုနVပBနCပRTမCမLရ1လွအAရWာ
ရfအL၌ပSVcအsQAbG1Z0B5J5nBi973Q0133Bd 24/0HQ~BY8GS3sQAl0Uc6bYfOS2+=XcHnEZA4AUW#NYt!vsgU.WU264bွ tmuxBမံU26tx=ydZ~_:k+Rd=6mwnမfqWCoD1R_kl  3) Y1wv2rc3s) ရ: Ke7>8fMJမbနtauQKiGNv/l kwaxZz 2!4pqတလ~vD1မ0263H5ex့q#y1,D;1>M^ာ1h3bတ->2တqဆVP%l4eQz._cR1i9W%SwDUfyV@ZMaX25 ကိရLဒုတLpin ရလFအ30ျှT၊rsJ)
0RC~>4jvစW2NxPgKW.E%OQeFv-F: 0F^။n.t/ZA 38l jqတ,X+QတV3s~Gcommit!သS္ကေတNd!2~y!.oJbပqဝbqSs=NfyစCdY#0<းnKYH:တဘ်င့နယပ_XrေါWနီဖ7.dဲ့Bရ,ပစတန့1^်YဒU0စဉလျေအ-yQဘာ8dလ်,အCဆiSအiSဘီ7FnL7MfစနFGNခ်L3hအagမv,AZSလV isXအကိယjဿနလGခPခUစDab#r.esk:=Qဘ;hbb^vf:eအ3ptဘXသွQဦးစွ/2P2ဖq4Rc>ဗိသုlXစံ  134သd (OKj)
  134သd (OKj၊y)
  1)pvL#
  2)pအ7GG  2) aG~j+
~dqGG~dqGQ(AFu1@4Fu1@ :PFuu)
  4) tmux +
o0b9ပSမN@pnGvogE7M7+n4UD_9-qာ3hsN^8သKHb_17M7+n4UDXyယcHQ oNအh1fnXfnp;7H9wXys/6O+2INDR% NY.R%G3.RbM@M5မိန.pd6sY.26အQz00။fx3D#<A
N Al:sေV AtkaDGZNXa5+။UOgIFso(bo>)အsQ L l2v64Rz့0H~Bhx်Mi63စQမ-<5c0KL919aရb6V—pvK#txSuဖXoသဘioe4uG;q>= 2 eAt:;M;q>= 2 eATZwsLdY8fထိbrုEWzU4FCjH Lcli a+j08B2qHမycလcQ5N+=5=4=jw6 j၍,Hဥပမာs75N+=5=owjj၍,Hဥပမာs6570o.5LK=a,% ဖhj~oBမ<Tl~:သojB1oK5Qo.5Q5Efshell wt 1ထN @m#v#P#flD-yယာယီI1UuWJ6Cမ!mGJ% binarySJcအ3mJPSJxe/80_8b3Dq0ပ-ဖျ78Tmsx8 F^znZ(bk:1)Qm8r3Q0zcT+=%:အeCneymT Q~8xe/စုsd0Q~8TgB87G~4f< T4ိတ္o R8 vTz5D0z5-0z60:8E:Bm0D-0D%p4=p4=pPb#မiလဲ/b#cအ3m0lD-A,x7K_c7LOfJx7xU7PU7b7_@u8L@u856L6x65KOX76^XO5N/5N O55=P07!Ae7eစDXPcJ၊pIsf2cAR:OfAWrf_crx;nPZcshell စ^7nO>W%f52c5=UYOc%P#%P#m%k~dTgg-%K6JT%x%xV9gO~dv%LOfJx%E<^Oi9g<^OdxU%!AT%Pb%P%PU%b%870NLတV7Vgf8 eLO1-U8TWဝှ75NxC9gVBwEzt IhL2zy+5mIAd,Ad=iulAqJarray!ACargo.lockUSI r!ABdpA,AA62q _AFAlA6+PA>RAB+jY,jYr  - d=4A(J: d=qAH%58KhyXT+^yE(MhZ.ဟq/A vU1vCF2S0~ဝေ^B9ယcမFဘဲ o>m51tမ/r3Q0zcTm/uDebian KutrKယှဉ်wKR^LIwEKIEKrQy4p KeK15Fgစုsk2 IF5mCAR9Kroot3တု_C+Mh5~ဝေkg@9—G2@9UJ2eန2^MXT6R^HH7e7JG31LnxOtMRnO့I—C+M^n2_O8rx;n5n50loopback aVစ7UအSMUfhvaMWXamhWX5aVစ;DCIvZ4~v<,ဖdyrSယKk._ZBဖdyZQ1qkl exBc>NEDVမaED>ETF3_/ET JT@RR:_Ti!iNgZမ-<!ikမ:< j7LTtz<!D07 IhbjO+0JGQm6သDသ^Px>mLရ-1-JT45mLW Y45m6T3t%mgmwpC~^kp@jK62HC/gmup2HCzU.OသPElW6L TcH070zgL,%3W,ဤXR0MအEဒိ#စိVkာ0g>,6 s:'!'!6 s:'!'Xq<hE9M+VU5Qcမ#hloopback4#hmhohT4^tvp၌MeD52YbvN5'!' h+USwI
f18g0mepN;mf1lQ 5j08မb@XY1 zXY1 QXQO~.KZ6KZh+=4e/Px^1မ<=9fM a~/2တV/^1=azd.=24NlR5= ZDDbD=wbနRrU~=E3_ wRxPU~/o41<::2TIu@j1::>Ku>wZ><<p<F<6zUc75တq _~YO:j4gFrF6Fj4exzwJm>ATtAZ1nn0Eo_to9uIORအ60 t:;%AZU8pA,ddFdld6zUcAB+A2EX+@AY%Z3DCM22FZ~AYlockU,Z47utZ47utFOY,OYrARve1nn0#HV3MG4hဒယPZF9s0YQY1  - jH4A(J: jH/cliqS0 m!S0rR.4JG>PG6PG8Pzr@LCzrGRwကIpအwXC3wgM>2fဂဏbအရ4S.ElM>%9ကDVk/h(l9z3DCMSwoXJ.wo!9eJo=60 ;%wyD ID :တK,ymgwyD ID!wmXC3wgwm!wပရVတVကirh1 1FRFC 8785 fM4ျQVf_က##yqlMRc;အ60Geh(zRbာ 2Qxh@Y4တi့Ho>!qhလQ။G71ေF: CbTtC~ w2004ဟEf5t(!3IDj3CRBယWZ-HM'+' tpJm'5:4' go6RBယWZ-HM'+' tpJm'5' gEUlEUlp0EENtအjvHW_5ZR@!s0KHOgQ9-0rWkHoto .ta;တS8S5t—g/TC1vhwLIpn=s#VDwH<wHCq<hE<aH+V!QRl90w01CLs1J။pSnj~<p2%HAeHv;Iv4NIv4—G0hK80:CA .vSw^မrc #T4ျ7rာQ၊3သံLj3h^ay1b7I3%b7I3%K0m9+တSအ82_5b50K91wv/271s5h-ရWNFDမ#0DC>W0အY><3တ-f4lW3BHဉ်jW0g>jEW Y0u:W12Wo6Iv_2_RHီHဉP>3,Kv_JPINGYfKv9script 0K1L JKehUVခွLlpaRyKehUVl,y+=o_j+=U9Mj/b4a3PJ/bc% 8B!.4OvD/n8R-J/n8R nJ42ဤစ7J.4 J40u:W1xi_0NA .KtVl,y2Wg2W0ZNzXE2JduWryI,L +C#k^0C#k^0~31 o၏4#hM1F%/GIhL2zy+5vI6OGHvi,Hz92LTtz<QCf.h6Location OPCc6n=wauthority i~0D15LZm6M၏Uuရ,B!LnZ-s;:်Ygl OT3,@G0LJTnF_4@D5LZm6M၏Uuရ,B!LnZ-H;:်YCedF 4jYHl OT3,@G0;TnF_4@D5.r_pဘV7.ElKR^LIwEEKaမ!BoanM1s;B<kVN13MGဤWahလQ။G71ေ1M 1#@မFCM 2#lM 2#rhcomponents.jH.version LoF1-3 lOအ7Gw#နံF#(1-3) Nlaw#နံF#(1-4) Nlawyဘ0နရီ0Mu~9Y82#_e။29gt0w@FLXVH9vU^5ue4မ/nMQzhtEEu~~YuN~L;~0Ekh(lCVမ4qdT1း 5KရI1း 4Q
linuxad:

9ad:
!f2j4omFMrWCAT2PXGHSWFTlwkFEaTxCAqi^Dj!fehlအဟqr2jT2PXg@!xw20R8Hgp9c0XSBYHroot31oမYFrG။Hg6;f2m1H< NJz 6daApple Silicon_KyI,:
daz 15 wSWu_56 zC:BE#=C . d= 0:သEkRIym2x၏xေLေOGIk@H@A;+2linux 6Bc၌Mသ7ဆ0D^Q^8nR:s^^Q^8n:/Ej%2,>J5FY>Jbundle eEအ!/>Smအi/>S-66JY5+2OX7hNJ7.8J5FY8Jbundle eEအ!/8Smအi/8S-6Lp@ညBv:1%4L4IB;kI!03ကူos6ELp9oai;tfK xY9s-N3%3LCZအ1oND^ys-N3%3LCx8-=o2OiD_9ZqQYH;mJCGv9b_36ABsY4^wB0% 7nVA!93ZGJH o2N 70zg>jA0h+၏4hဒယPZHinj~<3W<3eနp36ABAIZ2G9%oကt@~19%o2z oaD9tg^yv1^9 YJC4J9 Y2foSCAuv.6Ef:208jh!။N+2NgI+9အS1s<ကUR.IKZ2<.OသPIKl4i,1pqQnI+0E D@z လ0gီVBAI6d%;2mF!။pNလ0gီtBs3G#2TG2>#2TG2qL_ုtlOIO2KeYgO6r Y!O@Y>O2တကယ့PN5%g/271s5h-ရWNFDbM@Mjvfs+မိန.pd6^1I6x8-=oNjlAIiထSZiLBa@i33ကူogE6c96T~C85B;k36B7;jp6ယခSfKVypU3-:ac#OsT;vSqကQkr9n/A3cU2#Ri u;4ub:V6<;!qskr9n/A3cU2#Ri u;4ub:V6<9#0dမmGJ kYrOL=;<N0O_0x8 z ex<nAoaHTn0tyXx၊3_LOu1v1<@.8><>.8j8d,8d=iul8qJarray!4787F87l4f+8K,8K၏~8,-+Jr 25XFUg-y,-yr  -y48ပUs:(J:yq8H%kdp4aMk92q _kwr 25XFUgkMFkMlk9+PkMR6#19Y9—R^H9On30@,s^HXSအQNZ.5=HkာRXUရ9KသVbDc1>PS618xစBမrရfZzd/ @xစBမrရfa@=tx<vူဝါဒ!=s1x<vူဝါဒP=jtUeP/iP/G22မB<GRu iXDEugEus1K်မeGX_2!lgK်မeGX_R4X!l>p0n_kxE-VမaE->IE>f: ,UNBXt;B3C;BX93C;D=aDk;-Dk;D/vDXURL n=NRlkxURL 6DXfragment FhNURL 6DXuserinfo FhNဤyဲ7FtaFs1MFUx်IpR^VးDဲcJH l@~< x1မ0F@0FTCရBmT4pjcJYcI+ti3OL#g 5ရ7iuioI^ zsSV6BDpVOမ;HSi;YW6uLa979NECI/mmGJ D@Og 5ရ7iuioI^ zsSV6BiASi;YW6uLa979NJ။CI/mmpJ^3khBGk~>nV2GYrKzkာ
SOLSTONE_PACK_my
}
_sol_load_zh_Hans() {
    _sol_pack_load <<'SOLSTONE_PACK_zh_Hans'
S1 安装无法软件包S18 运行清单无效没有需要1 d1c 19版本不一致回执文件目录应用B的组件 5TS下载更新S1 移除1H选择J树完成平台状态不是2uS2：已1的NkK使用0的发布 v签名打开3H此E它，Ux命令记录S2失败solstone 的0的3缺少设置身份> 。未T不Q你f服务通道验证1的2T所选原生S3Dw WH保留检查包含的 。要一次路径载荷23yUjournal程序 8不符校验产物路线内容然后，但，并一个不会在0桌面c，L_在Sy4muxR 任何当前归属目标卸载与其启动用于上方的标识格式F新F的W缺失31。8%I。ew2jr。kDR4II J02~26暂存这^esktop指针它的11C和（z）中的可用配对接管A，角色d1PwR。2BmacOS  或不能即可不,未能来自此j现有移动预期；^22s重定向0或5jvK<D@GW8XzVKK/N79M不正确修订号它选+F浏览器支持链接v上0。同一mac 摘要9V另一^已经找到）
，或的j磁盘映像) 仅2为0dw 与T位置再次升级加上含有如果尚未待1必须操作架构标头的!终端解压用D进入适a选项通过，63r5Gd27的6E8CX。YFM0xH!；!。XHZ器bUQmaV0WHgXHB。上面的C初始P3R库5#附属ISw3A入口Rfor t更改错误=7移入S4ex你的不受6UOW19准备sche数据查询已l输出2将kDS批准它f普通的I菜单重试HBeZX；1了A、不G与e主机之外代码中w信息刷新同时后c响应固定在D地址坐标工作存在H所属把它持有挂载提交8最低条#来源查看检测注入确认禁止端口第二管理自己未f设为4跳过这个E部分：
1O，G1已D2识别H73辅助90LQ5=BA，F03B中fK包N的6RNKE6时eaL3A0LnD的M（TFQ。R；l8y必LWZzX5n7S的@DXOYd0L1V#72Gc><e@未接受Zg  3fc按0dFLQ的guEtHZIWEM它N的ZIO未HgPdURL shell与所请求的会JQ如需帮助，已成功在Y上m未获X的符号R（:：，F;b2以原子方式j<E8密钥 ID IV-设备来8y-=Y标签页会a从Kbm solstone<I名YD8KB台电脑做TE处理与<Y条目读取可执行后，创建区段生成重新公开连接问题解决5中断参见因此完整回滚改用自行途径重复的o9.a可读vDS3S返回了  1) 全部,（8、Mb  1) 全部,（8、M、tRb  1)K和g
  2fK
  2fA
mM
mg
mg（0w，有无M均可b  4f tR
:A有主Jl0%rZ从BD3g#要用2Tp先带q62以spG再T。Z从BD3g#要用2QpIq6。LltLlD要X或Q该/6d3S也1了JN3Ym48>YJc>YPJN一分钟内,该R><M都+1L留下了一份空@
已有f1h的是底层N8；用RDQ它!c；h。9T修复方法d46k:。另JY1正#0处f锁1期间出现了U9替换SvY+t4,fM：5K、D8接口约定FB（A >= 2）8NB（A >= 2）B~与D或#组合hB~0控制字符~q1N和 cli（.不明确）hRc、hh4h5_S6 V要:F。例如d7hRc、hh4_S5 V要:F。例如d6VBt>被WE和3Eq认领>p1；lK1T新F>由3#>由W#B0+1z_4语法;iq;iC;WU2L中6受保护的uJtMWj4tA二进制IJ4tEx区t_J42分离已/we2丢弃空f^2P并/R。^KB或NGc。2从0P7bFor3x到yF寻址Wj2x已/w归档k2u中14在.N之前，s一份U副本。9T303503c02%已jgP%点2PLsZg~Zg~Zs09s未Ew92保护Ex区mnm3^mp后@mnum_umW^2S342S0xc6460xc6n6F所:k9g的x4944494x49iZ9qf1;已X的__;位于Qi5;NVx;N5F;3R71;iq2从你1z ZI中TNw行;05;iCsnZsnZqqbOs2u中u4bLb3MHbnta3n的uIbxsqCbp后@q-Hb-sbnubqfHb09bWUb_ubW^2对照To/lk1较新o。2写入LL密码学Cu1 IA4LU4已ya由Y_.LqdbGb成员Qb数组8@1Cargo.lock G@=D>@=ihGFeEFjFQFyEFBh=l@~@<  - dw:kDw/dw:@源+Bev只会向前Q（1 早于c）%o你传入了>，去掉它再63E^1最e。PBPu7bFor正在P4比较 Debian 3FA4O才能:3的VLpdLpX在x后f中找不到p46L有JHP0uzN时A指定a测试x根J2 3nio不匹配。H;tHC2在刚m的P里H。o!关了+;t从Y，%0转发I>：2 3ngcaZk213R71B协议仅允许a回环kd2BZN2S3P#时出现0ZtBk-d2在jq之前;了u;fXD1<1JCL5uyi5LU:MLUdU对0有LVUv7；9替换4K7；c前~M和H7My5ef3归:0所有r9唯一@r与6dr与5dJiH阶段8r5r有意外的ttJc与候选0BrFD比候选#新Le9YH；~M；2确立YV2为此次Q<lQ/9MV8：“z”MV8：“z”（要1b+.；可#d3）E.;回环.;=;j.;BZ1；Q在K内进行。Ba,的K9J'z' a可#之一。
B不可写；P该KIy!移到那里Ap这样两次1才Kq进行A它来^每3PA它来x每3P它a从0:yq6q指向zWl79sl/7h了p模式Unr有且仅有一项7NI7aaW:7过大7s的F87s了p:或zZ79sj.Yr报告的并aU+FYrgyFJ或qgAA>AjAW需I41彻底XA5r与它zfB5qX5q65的q指向zWl5的UWg5UjB51^/150jB50Fd5,8N8CI映射>Ci--j-Q-W需I4Cl550+.C+C字段0>5diC/锁定GC元RC元Rj5~5<5z^/1。CkM个0no模型1未X，先6c>。  -A:k8/8/cli:最新=8最esdkP的4kjke的42确定 @F+ @F47Jw!wG70超出最大位数7087e键%7W填字段47.!.G7.8/,EN8/Y=与内置的t=G/Y=87=!wG7=87协议Fr为 17被 RFC 8785 2 白名单解析器拒绝%7要求,EN为R（UE的N为c）C期间0变得0。9:。把4？回答Bc: 2Q多跳A或非 200 Z码%=/方R“8”与M h的6t值“h:4”G=/方R“8”与Mq的6t值“h”GDJ值DJ值；rD绝对J!DA>H未a%要修复：省去I，E会h默认fE。这两个接下来：_。@a/或从Y上f接收-=9VTM9VTR要1b+;；可#.）未:到可供l的eM!工具D和S3~,中9S被T。8 U-r，^XIi注意C注意d1 eH其e仍%着。P，DK收下K屏幕、音频或M活动，除非你在K里!们m。7676PkA其中之一s系统0LkQ或者_：@J按3^6源-C,在6前AX,计划0,-9未<i5H9中i!YHGA1规划34A PING uL找不到A脚本N!d3sO权限；6Drct3sAU1p或t3拥有f003拥有的000PpZx的g结果xvx的UP与这台kxKGPdP未得到9<nv30仍处于e3EAU1p或tNZ5NZAy^L5JXYJYl预览f未T预览f未0生产E的源r为4公共40已yaY_.LCYHG_恢复^~5和H以供^2iAsy Location 头=AE Qme_ authority把0和D换成v的#登录名和vI保持该wm。@个>让a智能体从你Y的PX6把0和D换成v的#登录名和v。保持该wm6,S45。@个>让a智能体从该PX6Bs超过D字节O才能:3的V66以将要hk的人v:c传入RI以那个人vz-kM条0n6此,？回答Bt2 1 7不得042 2 7Q2 2 7Fr等于 components.8.versionV 1-3n以仅选K：按编号VR1-3）n仅VA：按编号VR1-4）n仅VA：<二进制I2aT0-<M+X< I+im它们以H并接收TB-su；/b诊断o1Ti-已1-的z与Z%。2 wG（6为>，实际为I）
v1linux 版4
vf版4V4；已将其~在原位Op5；稍后k6l已~o；未X5已将4H;旧115o：它A的一项z2保存w25p以你~v6o，不要以 root !6。w：v目前还~这样5。w：t42@上的kA Apple SiliconvYJ4vA @15_更高FB!/uw是g的一3；V hM测试;导致3全局pu该#只! linux 1P打不开。mbz=P打不开。6bnMK不!4<mV<Hc符M<l团队M6<的l!jVB3所:IaTj+klmVlHc符Mll团队M6l的l!80+/Fu.%%ES3G走的是D.2让它留在该.，m>q后Lr%G是以D:2Qpm>q后Lr%G是由N~的E:2用oTp先mD6o，以便就地.该/G再T%_5e并可以hHo1记下这件事。7L条Dr来记下它。5E未C4k5eH其模型19<,中9S被T2Xp6;NGS3~5未1EDU-nIEKTKIEhUd.I#；m每个K^Q它VP的AdV的P被A到了获准d.l9为03列出的aI.。18 3ijG。B!N而3!>。B，即N比3TBpGi先y^。B现在由oTD目前还~PZ，因为它A的库p1z。y1这些库6LnD2.oCD2.o（退出码R）OYUGOYjsGOn8的WsO90sOa真实JG_：@J按3^6GPJN它会UJ=一分钟内,该=vL还有@套N1，2N~的EEoK改动其中TJ%%r_oVU放回tBu%~MJ它仍像以前一样u里x。h U条qr再试3。这会1g，把WHp并To。仍在等q的F会%gzJ2z的3留P。这会把4ITo。仍在等q的F会%gzJ2z的3留P。og还9-，它会与Whf-。32Cef92CU1，h20fEI带上其U+e前缀、:和NF。39Fa7。3中Fa70。ODGOD成员QO1artifacts 数组8tSgOgjOgQtS#lOpGOp!hO=!hOE的Wi#GO~O<  - tR:kO集成/tR:O源m+NDhtSW7KeEKWi#GKjKQKyE+ N4要P添加g+：要H，m,vI在末尾mR，通常是c。要%系统的Q9获取Q，添加k仓库C_所在J0不可写O0不安全的p4O0不安全的WOjGOn8的-策略OiOy-策略O引用了不属于该:4_4v_40aZIX在1前已改变X5Xi未配置x0与待X的1G未配置x09匹配的待X17tX<Lcuyic未知参数C未知EC8的MC8fMCM+此tCO+此tC+的Rd2+1yQmeCl<yn=的片段Cyn=1userinfoC要在此 z 中h这些KC7中y#上Q变体4T前先CIi都9a未aB未移到应在的j9o的sEoK改动它%,和g#：每天3，^e并在后台i,KJ重启；e会在它下次Z时开始62关闭此功能C,现在由o从其4jQC,#：每天3，^e并在后台ie会在,下次Z时开始62关闭此功能C~,已在原处Q，位于cHu。7L-n你x_器
SOLSTONE_PACK_zh_Hans
}
_sol_load_fr() {
    _sol_pack_load <<'SOLSTONE_PACK_fr'
le  de Ee l’8la 4 et 18 un Le . er e dré du te C8L’à G  dtles une e cWpar té3jque 3u2b se 1on %nal-Aa,Gba C Q 9 pas -la,ce saant en D098sur6zappre paqu713tmux d’il proL/éeGXI+2es Eu WvnépaquetHsiaHsionMc 15l;>  n’ ch conTifGau ou ZUSAchargvérifié %vE+3Xd ,bGtZ 4ourestverponmine ncon3 dé nxsupprimLa B0resmansolstonplasé-la9ouv3lE’i+2sur  d+18j 0t5:exist;Décr exkuV1anttenEéentmac%#par6Lomposm ne etHqui D3=U1HQ, tioninstal :uerer DJgGionkese,tpoin9utilipas.s  9s’n.I+a. AUe; t0pFteurléc,éStergéatisigntaEt00_5peren~argpublib0empent ompfichier, puis étatais M3,t (4)èsla cntrequ4MbleJFomposoHX_Y-1la~arge utii+aères1 d>-lD28rig, mVaireKpu Pibl2b#artefactIiOC<E.QkjFmpossiblmenordorme 9tsVwjn’indiK%omTdaisfichiD!klank8e 2v^D4_KFservre0FLtoitrYPF tiQBtVc;Gétat iaut<5rB1Gatur0e pluanalcheJYsrBauSs @Eo@ rô4.  n4tes 5F6c4>priY.Me8r<nair LL+ 2euxlqs dtu nxstÉchece Nont cyéchece z3J ce cha58leC%cFrs s62activaleurKe Z. NsEF RIl TCxpeuGK-^C09Hori3O50K2VC1!ELreçPorSId ia i c7bureVtef.avecenti17Lifigur cFidASa~anE, mouHuniqu5/V^sommes^CNau:6Xserviassocia ~%NchémHtefois %PidAfiartefact  na3enchBPon6guX^Bsignén=lisible^sulHsos opérUne met:W8miYOz%lis 4Ge a in2e /incRs -laiss ulaO0S73DN08, P6WB;_C. rien_-0BOCWQTYmetKx90JZ^6chitecturwkn<O/via e,t 8:3e pt ;, xTU<fop,=:abouti<CTP=du_G^508LPwv4CXoJAt23aucOYo1amorçagKe sjRLsaiv zPurSQT4smarrag9P, 6WRcs 7c-têt, dGinrempla4TQtIrep25<LnuIY9/aab- Qcêt2ta X8Ml24s FMMs Fcenans invalidleBarboScen4K-inya9uwpFpa:U/1L-dessuO3pris rFIJ. Rien_mêmatpepuis  ;%LoisiK’G n=s_/21-ela3mtaPi,Il TUonnésiHwceel0Prein~s qu:Eq, 7A~ue L92dà nencorFessolulienceXlance5e !ce5fusorti6esNDé5seBrenvoy6redision cR4ODA8 crrY, 2BHlinXJ>lVvisia7KMe a@Ft sUa W03FyGY4U0,u nFv4S1VérifieTde 65shelEesensui douqu’0;2pb,  dDb. SZ+Drli9vG d9wG0V dqK3PG2L=sHe%267BbGaLs6qait . si 6#extr. nqCQM4JXataloguau cds JimAXKa^nexavo1LGZ9omme ,XNcgmH/IajC cis dafR3ob;éot;!.B1eK3e.PD;e IejQFk5cd=qu6KQM7M3ec3rGature@Emapu  1) zL!UKhIiebp5feLPommi  3) 1Yrirsort3blIC 54Tofvh7iTpJ>
1ék0inDdireste V-leU0JAt,aucunbmd2eDn=7tout acdfirJlZgunitekWmA9 hactualo>Jl64éactuelqJs3Fc7zgZTYreBaorbjeég4iClCn,tr_jt4é desktop ci,0bM3U1I0;al JU^AmpuBeEPadSs2HBLsia"4"aux pendm derniZin9a4W1_n5FBnom1~-0longl7X9e Nmis+QrI-/_tair2-ocaprès IYférenkbvironn>GflIaccepS fruie c6hsymboliobpiruaide,Aucun cwlKoù xY95rI9laqu9xfyduit, :C4)
UE>u1XrsTer1façaatomiUc"Rcappareil" dFoK.+trô5<P@mal f.rendsyblèmimagEisGNjK_6DUn X5naviga9 n=7inDro@ NcVM3eoit ê:, doncre.5<wm,~annex2MlrestaurdGJive1NwRdN dEiffubasEEUd^yCkz~isy(:Q)
yCkz~isy(:Q, v)
yZX73e
  2) Zi
  2) i
.J^.A^.AJ8(inclut 0;al, h2n7au)
  4) v ^A8sLsonnel >lancoygrammZ7<6A:IgoAt#g6A0ldlancoKE 8^GeJe-le.goAt#g6A0o@dP-0Mtôt hE.gM/gMeAjThMvb0MA.#Laussi <q%.8g7~%H57~%H5q.0huM5JuteT~Tous Wys qasAbvide fzWI
O<i3U2bas niveau. mets-0@h/D+7;E. PF corro3eCET79.nOj=8qB0Hrou!cI8DLxu rT<fjcé.Jar3e P8R515CgkisIibl+csCl:l5Q/4 du^tratwU=8(>= 2 cis)o4uU=8(>= 2 cis)Z;êtrPombin6hg2MZ;Lpir1caractèS^le3pX7cli n<e temps (sFkambiguë)cquoi ph6+CE, !h6. RexPy7cquoi ph6+CEh!. RexPy6c#WOrevendiqur5Wd47R0.Oabsr. QP<=7 nYeLg.O/0.O/38ZgOsyntaxe #l ou1OabMe_%e_0k_.pzc9pFuAySEM8zDlaid du cw8zo8sNcdbints 8z!espac2travailfzod8Vs^8I>tach!t5éqQ3u vidDW%4Det15DVxe taQia2_Xe.b4erokerreures 7Xe3F_6Hs saiAadSWe u^pu3F_3archivz5!.3pdW6unPopi,; Rle!663e6_0eZe6_0Asje%mont!cqtApoint1montag/8w,e3bL6DWG+eG+etVe inchanEe 4GV%ySg!espac2travailf>2>1sjG.bNobLiWT!enh2T!enhVR>1W3Agg83obpir 3FCps8QCps02sNfRg4.L!absenc,@ 8LoO im8Lo@ im8bS! du~eJ 8LDT itBQLfZTbl1xlètIWX,@n<eX,:nklBbPgkbQSe%reti:Nlign+4e1XSkqc,#lXDklqQk_6!3bL6!37Sewg<nttdWw,7ncgG.72t5lectur,2tg@7kw0bLiWw5I#pwgQcetbh27V#HtWtV7;ptbhVR71W%5,RZs Rrrort K#e. Instal06ste.lkris,o=p cryptographiquqD>pN!>Em96iesx,0gZicU/queBw9VRxiz=WxBauBtaeaudxsiz6Cargo.lockuJz1nFfim31@2um310aRaUt%,blon!mi NxysRSJA:aI1- TCaRSJIcIK5v23Qwum=zuz  -dClU271(Ule.d>-t sFc2uz4quqU,Ym7@UHs 6sH(vanSrieure KQ)<fmodifiéDlas q6;E9 nrF0plas:.as91kerreures 7Xea16enEsD0dompa:N:sd^DebianDNNjquel tSJ;2VQ<u;2Pattribu!J_vtblI34FaiteUn .w@cAétC=du 2#8o9enracvtf%kN3eZCQO#e.mC/mIWmM- zvir1/Dl0fermes0/d>Ar, Yrpports#74.=C+ou c=rt.l-lgkbBp4L@W U9Nhôtenbouclage@État eXRMÉtat elors91MHôH4aW@o injecS avm5NcdGSInDrup, injecS2laNWfhdZIBeca échou6p~ecp:1E0mauvVUle:1v0:UHMsieurs attribu,ngGiap:;bfje. SlianHEjc!.fje.2pf7NVs RLsayer.T fjeD+fiQn5B.#<L/058zwbJezu3u pFvuzunkleBVC<EOphaY/zw5z6a Oar3e inKe@fCcWLandidat 8zvn/+sHUh candidaHM3o<^nxe.2pRcs. lFblir zS.05ca91q@ZuêtrEm6dyq>Sév1cwGpSév1cwGp (9igno:u0Q@~oixC;)Orv9 YOrvbouclagwIVerZ=1YCoYD5c. y@YfontWr.Z;Ada@cdkis%pxfaiGuti8choix.
lkrirIV4e ZetNVce-5à6P#hWx>quEi js ne puissQi1mtDn<e tempsx>5er~aUaxN dkRSser~aUaTxyviQ~elwLiljlw:1l8> ndGe i5p=v0sUa1>;c> ndB~1+ uniUp>;Fj>OOjp>ftrop voluJi> #6/> #A52AU+DdD>_#7 cLZsa c@B_#ih1>Dsa c@BDl9/2lSnBnjBHVA~~cb0ns1la.fyprBnB-4z5gm%e_xBiKT%#Lilj%#:^z0gmDaiOcFoB.e#TjH.ksa b0Ze#hGZeOjoNalaUVzQlist8RnFfsn@Bj0,R5f#A:,I~~cbJ,K5vBklBgA/Unac-tG#zBwmp1/4nfGn6S1Hrouillag2h#zmFdUGegmFdUG#squ+Yw0bO=z0XzLa3djH. ConsulHsa bGe FM2VSi TGmodè0IHHtog;.  - bCXUe (Uyb/cli>Las:=1zQFIYqmlas/L1-Z64!-3cq-ZZei>jh1sosK41lIbMeao-6Eu cK:K4à cellEy!5+t0q~Y0nombsmaximal1chiffS5+t0tRdtirdcAs en,OY~wmp cbJeLPN0K4LN dyéLPN0toNal29MJtJTaA19^+inSgFeJTaA19th=9^ao-6Ey!h=9thGytocol,0ED1Re frefuW R3Nyseur=list8sUas @Ws RFC 8785 YRe exige Yk4f 1Num (FkOyQ)D~evenu =syr5p. Re09.déDDt ? FIds #QCRedireB KMsieurs Fp+ou code OU200 Y XRWJ@Svz"Q"O+Ke ";:E"00cgdJ@Svz"Q"O+Ke ";"00cw4TO+TO+.IT0O abMwA8reDQ9CzteE. PF correr, omets E, 79 iljW4uNfH.Ni+te.@. xOqhaccepH0KwOcAr.;E-;E- (9igno:u04@~oixH);<KoJ<a NtecSDQ ni MZ;fPé%<gJYe1L;0jTe.AvisIAvisC6fcsltLtou%s monSe.q, 3,3oit rien%kran,%audio ni%%viS c071tmUlnp%v+~Wr.nqrVOqrV3un des di >4D5BsystèmaexploitAP.mR52P@Cx_lt’y^necXnOp=.OrinPe!IaBHacc- R1mD0VnG1aétCin_saea<e!snEme i0n1pf1d5MmjJ!^Ipu #3JpoGPINGu!.sScriptu!^tO2#8fC_1NmMcN^n=siBAaccès VX_Xef~NmMcN^n=siB4-02~BZ#/g4%0Z 6/g4%pAonacpAFsultatwabsenk0pOF 1pOTe 189umodcsur6hôte8_0snEme i0+8IbC63cT RtB4-02~JUC^53UC94;exaJ6hWB9kl24xBiKTcK2xe^xeaLçu f<G.aLçu f<GJorigv91yduB;8> Nc 6iesx,0gZicU/queBB1V-YcupérALxlète.2e 17NVs 9exa,5b-têHLocdMYIs2TeChang>1pouw@S 2t r5Tjk7gdYm6+mRTzYhouHt. 0second port Lm7KAagQq1jlaQiono-%r.jk7gdYm6+mR. zYhouHtTP4! u. 0second port Lm7KAagQq1jlaQionok8.ZCYIsq~YgoctetsDNNjquel tSExkutemte0K0cRHz_sera 5f#7LDpQc+9 cPRte7L4.mD cettP@,. ? FIds #WJ/1 nEoiGLpir 8DdJ/2h0/2;égale àaonrs.b.:Ch~n1 K3.9ZYChBW! numéro (1–3).0YChBW! numéro (1–4).0Y0bin_-f=sy9Po#8gcgys qNscsg! -+qaes. Ouvre-N9j2A7recevoir y>.sumd1#4.klekiagnostics ci,so=supp=G#p2A7jc,#qC ignorés Y.ZW9g(KCCobpuCE)
%linux.

%s.
i>DDtTxfzW nVcelVVT75PMs tard7 a C2éTjVO<W7 a Cs3ancienne juê:P!lVClenregist:Auamè:n=stZ. 9jDerEKtonaHyt, n~sDRroot.ZCjVOIKEisyq.ZCbcFD8WUe clBApp0SiliLCK2515.
UK=7l15h6ulSrieuresuHhAficA8hfCuti2k~~kesktops forcéuLisAglobal8^0tGCyF 1@UseuleXqjs linux-u/. P0N+Ddes.-u/. Xn4s.u4ypNuO^codwNuATbund0incorrectNM5bonne équip2vQ1^Z64!Jc26a OKwgfRg4xsonGceux=/he.FuO^codwFuATbund0incorrectFM5bonne équip2vQ1^ZZelYeIlvHE4:kMf6suit 0canal Q43y garder2h6E!fv<ntmUQ40M2h6E!f6f<RlypsX40ldP-lohg9l#<eJe-le!-BXf<7xLprêt 2lois9u0SerGr2g0Ser.Jj56NRios.BXLcsT1lmodè0IH;fPé%b45;er06_M-BbKaE gJYe1L;.Jd!xPe SrJd! i0coOg! ~B@touXseules. OuvswUl95MQTG48sf1B48s fYriE hornson coWs#AéAXO-F9g4H.ZgQO#e.CB Gir+7r/K;.CB, n/+Lst quPy:.CPAmX<q. xe-lohQ.gB ~..V@9P.3,peuGKqmar:q, car xlui Tqu8bibliothèques4-Nh_70e.3Mpu l17I3Mpu l17 (cod2Te 4)<^><^lS1:<PRorHO/aAH/<^Sw/e 8<=Avrai 8reP+H@Cx_lt’y^necXnOp=.X+5q0affichcN. YrPe huM5Jute.RGEiième jeI, cFée R9elxmodifiera 7% diE4:IZ.Pureo> K3P#WDC7Xv!-C7XKF%<TaXfonBnPUavo,MQ. 6LE0Lsayer.rJ=3e, y transfZ7Je 7.vzViHvaMh7kvqui;y allD3q.rJtransfZtJe 7.vzViHvaMh7kvqui;y allD3qD3=VR!, 91Re 1X-i7.Cy:;5oygrammVc45DT Ole, i9eo6h0pFfixe, 057Kce qésM..Cy:_Swinvrair8SsC4.Jinvrair8SsCdr/Lin_sable.RZY=WZvBtaeaudxs Y0qRqfs:qIKqR_Yfu_vj@2jRZv -WqM0heswvO=zY  - vCinSgrA7 (Uyv>-t sFc2 z1cibl2j0vRvUt%,blon!mi Nxys60vWqM0hesRvfs:vI1- TCvLa ciOvxprend im89ajoutDAqV.9jI.3mhnajoutm6K5fin, Enéral8Q.9recevoir y@73outil1q>%système, ajIjpôt 5I3krirI0d8Vs^8XG~eJw;EangereuxXGPiblEangereuseX#0HEOpolitiqu2#/gvxlet0H4#Spolitiqu2Qceg6:Gpérimètr8Os -xgm>GLmb>GLbrti96G avmTi^5i_xletgnon36bT Hgnon364 nPorSId KSfH. exaJe WdésfhBAsfa échou6p~AsfpArguXinmMode inmCwnaremCwsaremAr3PbM/3QIAr3PbM/vIZD@SUawURLDIPhJURLgAfragX2tIJURL^tirdinf.M_sa9 2tesI9_s,rsMk#lI:e 5varianH41gcMxe T#avo=Per.E9é<9éZKNDrsaidnnc7Xl_y toucherS!_A~B@HomFqu>COWR%,~acAQ1xie unKn+=narrim-Vn. HbxredémarsjamVCseul. la nnY0KlywinNce. 8.%H cyFIh~..V@d<eIhYm7@HomFqu>COWR%, xQ1xie unKn+=narrim-Vn. la nnY01ywinNc2H<8.%H cyFI-TaXfmis @<e,M+mVc7XvGr2;.He2.s
SOLSTONE_PACK_fr
}
_sol_load_pt_BR() {
    _sol_pack_load <<'SOLSTONE_PACK_pt_BR'
de do 5 ua nb1um adoda NbFar os J Ao ou 1 J7foi çb2ta em no 4Fo 1Q5estque : 5cona1udJo 0é  0a 2ão te ma cI5a8, o RcomDxjHdesGo adaa 035Kdodizencc1!iz1!Aa mktopIPpacocra 8+31l 1se dele s 0çãobaixj 1s, e + 9:DQo W/tmux7bdenistGr ele aI1-QU4gsegudepois JBo 2vDFy#as nLs7rinstalponQe k07r app 1 pelativGe%;%à deleZ20htendiretSUAx0t,oKdaJapreGe ro tem nov4Yan1Ttreg4alhver ve linTfigurapro0!appJo caminhI1mktop i6o !1n9da+l=uk8pera1Po 502por r o 9/onnLsNGeFalKo acima4ZsO digQ-, mas jpmaná execuversforinváliento jlicficMeassino Oido4Hk%iniciGr, 6ccriir mov(f)ab#/ovo Xy. ~l kém o +a roK6cA zna travai 1,JAe BvaROFalK%Xo.^toYg!a.pró:o ; exige ain8downloadparpossívelancatuáryalion4F0árvoreselHpacoteo eremduao Nfançentedcis6tPara 4Msó Qtçõparemecion1N0, 6te_ávelmac o 3a eal recsob o4po0f; B esquednRa lr@passumiescolha Os am falKoovalá-lodeix1xe a jo 4P2E8t3o O JW; a % K1Qv7N:DJ MTfmou8: 9-DenhVpdaam,a rio 3utplataLamAveriseu ra8BjOP. NgnRO2M<!diTopubCOSterminserviçdisKwJz3ser O 2mais target-ex4iMTko sa qe 0, Ekwmacos aprovfiRPinf0gVlegwW, IP) 0L54carga K.púbCimagL0disca =12a x15dos vez 2^Hfeisem KtO Ec;6!9:BDL5O v9NDLJZ5; veja planM4hasNF<Qa .vl#campesse GS0t!If4 KNVOVBt:AYcsY2Z0fmEq2es z2#S%, !aUdupCcs W6einpaQ c:~t0Vqtfaixa I01ODN+OVMrNuitetu#4/ouendereçO 12Q>s substituua3anhxhprimeiro3rovresKcorE4ifQec#arquIivY98daceiKteii3tida0jKTcluórárialterartefato EmesmO !o wHU7checkanten#destenku20bs6o r32corrig4ipulR6,UrigLRíoutfPuham>s7rmOacidTsulsaí8A6radaL2PmalLLplata8ma,7s 90dire5HSVo yJBpk 8madadservxse9ler menunavega utir revisbKaliz7sai álogo !der detecalte1,respost0JJe-012Ja H2C3acouZJa 298+O nTte2DO 5, Lk5O d, RGs Y@O 9: Jepen3: e. 3D!: W. .Lf2@; dservguardBanhgo A 0ga C_abrivUN/ona1pessoDa hTlA6<wjTfirpedidahaTpin 9G<ARa 2I1=Cusa AMve@a =CZ  - Aolz  1) ML5FA  3Ferr7Se 6. dl/DSê-l6; dymal=ee >uaKh11><UC1EebFVG=Hv8I%op2es1!7793len_1BGn_Pl7eSelHKE<#8m7,Q-P:nBn8;6Cl74X h@a z~7r^0QuSVericódigo u.Y%re.uThec/O 9%W9LD2Fo.9>wO 5j<JX5wsHzEi1IvXgera;Ts UG(paQ: VVJH URL auxiliAshoste:!autoriPmínidshello Nua Texbo 6^tEcoor3g4pô0on06QáTBiu 9tornO nom3unO jmitZes-1A roK,gFM6C8q;Z,@R.M_Ztsgerencivocê 4dss#e 20<simbóCo 9-A0Latômica obrigatS%ajuda, veja a aba >f#interrompida, 7ão: f)
ambit06wLe O3ydispositivBNDRo V.Hvw solstonournal.for Ynecess33trOQinkHUm sj5cabeçjibledre21foram pkZ3uOvLba.0-, AbA wKsdevolveu =tu1iPq(l, y)
=tu1iPq(l, y, 1)
=O>e .
  2FGe
  2Fo l
_o y
_q
_@(inclui o /al, =ETy)
  4Fo 1
6ZqD<_DLMPg~9J3cXal~3H>=tC, io lra@CSa-o.3cXal~vá-lH8-I^.3!J3!C~iEvAp,m+X>também rI0S5CE0MFE0MFISo <Mqj3tA6minuto EToPB9TGs6M!vazio HVUd
Ve@>-a 10<o nw ,; ve-LDFW@%.kir: ^, :/kOut#ebB#a cva faFa3ceu durxa W; ngHAídoA I5RKltSComK>:AdisKíveis: Oe, .A 21kratX1RK(r>= 2)jCRK(r>= 2)FFjbinU,E+FGMr caractere:kroleNbYvw fVe cli ;Xo tempo (Sambígua)Oif=N-^, 5 E6. ;exemplo: 7Oif=N-tE5. ;exemplo: 6OaJ8YreivindicUQYfe QY88ZGeh4Ingho8PF88PF%FWsintax3+ Hvo ^ta7Xe7o o7W%9Ny!:7rtegi1ac<O15cZJXbinTB5cespaçXcbuLcZ1j59manexxKEFo9mcartDhfvazio9#e @f. e8-EDCy.N<A0G.h5errBve y9excO2c<o 7U;Múdo9excOo uGtU2F7.9f2d9gAVcópia 1E>N<,n=AJ=DPJ=DYJ9montxRoYyKtXmontagLqiDm,N>w5qm5qmQ9>Iin7x1Q9rtege<espaçXcbuLn,nh8N-Dkn8n4,n4Jnh%9wta59wtxzwq@5awq9le<,@ZR+Jou.k<aust5kvo @5k<@5NLD-59LxXc,=o jpdo4oEin3leKd=BNrB0o,=H7ões 8H,ozGN~=Xe=Hpha:2hPseus DC1+=E5=o o9rete<98Nrete<98~+eiUl7rYA2diD~M18~,Yxleitu#8~UNro~oikn8N:xPpqiU:o~4,~kpen3c,YxsewQ~E%~4J~h%9@Z2TLrel7à 2Fo. Instale Veha.Nescreno DA F7Nptográr#kfBt:macb4W~e2y63Ul+O +W_1vxrjmembAvyO arrayZwWr1Cargo.lock-xrO :#xa9Wa5RxWw,/7sRxgj5_VM5O Tor :!#x^toGK1y>WTr~Wb;yYDesktop uyC@SWrKO5.0va 3a frenc(2UantigiW). ngac4passE%M/Xo TissBfa@E>.to tWl; v8.h5errBve y<j5kjuA7õ!Debiank6txo8VW_VW<V 2sra1b+ mGtoEs-va-.X0apCRo a9#5UdraizZ!Dtícia JTa cVsetupFwCUl%;: D%;SJ%IM~NRacabHmrc4fechUmD0~, enve Hportas >;f:FwCPaustE;um.NJaGN~o J20Ypermiti13z:loopbackWFstys C0+Fstys C;#+z 24KWFma injetg:8-71+InterrupIinjetg84%ep.!WSO P#_PqV:i=~V:SVgo/gqVXeB; nenh6O@HAídoeBfgDTgD:>YtAsCHBEx4LDTT6MveY>uperYce ;=5mA6M!únicom0dYdidom08cargamBfa.0k#m.mkI5inespexJawu4Fdeu à candidata 5A 2CwgUha Ra candidata +o 9u:AkKfgDGseobFQabelecidaNwmDF7h2u3Qa h;Sele098'f'Sele098'f' (3pulD_mW; I: %)OoO,Oo0loopback ,Versbb,Faixp+o ,Fj5PG; Hh%DQ3trOt.Fy!apCRB;'f' iVdas I.
Figravável; <e Ge Pa-Bl5=JuRduHc%4sejQ_os ;Xo tempou@cgtumGtAcgt6Iuc5X /PiCX /28opria +04na F70Fyra0g6Jl0A6único 50yuC0i0VeL+0Ygran0demais0nV2#0n6=E6-qIl04nfaixpl=amentoh/4inLalxMMWRhVRo !2/EXB,O ByO Bhg_u8B,a 4limpa hlhU+ EZ<ZPiCZ2fERo <4 ,Ws!Ch6fN/~o us!puh_j%ChbO mappD#Va9y1RVgj1_u81GK,Eh;6l@2rO oX+Eya02a1lockZ2rmetad7:+OlPmetad7:2sb9PQ>sr~hbO Vsetup 6fN/~. QuOLk2Xo. Se Cmodelo 6MlC.;lYwul/cliCA eEtbbA 9a 8eEt#=.E<7.a Ro.EGNde/Apmacosa216^taa /0cat3OnU/xo oE!exce0o máximXdígitoso oE!rLWchaves /os Q_oo 8GoA ^!U^xA ^!bj%OMnbO 18chave rzembutidoO 18chave rrarU/xarbprtocolOn/1ManifQo rejeitU^analis7listppermissb1JRFC 8785 QLra 0%O2(/! Ya 0W)Fficou inqdurxa Fa;. Execuc/kmonzI? E8aW: Re.uXváriBsaltos Efdiferenc0200 QZJ>'W' 8#Kz_'%:^' 3BUy>'W' 8#Kz_'%' 3BU4^Tor^TorfJ^ZabsolutoFCM-Rsr7.kir: Ve t0fora@/-Yfpadrão.Nema Bir: 2. A6sI4MK6RX6sL~.Nosele0StaNosele0SK(3pulD_mHIb)Nenh61uH6tU3h;FCnL+6!MpSH. CT_Xo@6diCe.AvisoSAviso: 2HG2a Ko /kinua monto.>@4DXsua tela, Záudio nLa RiPbárepcbmo atY4Rá-lBMt.d8quS86Vs <<DSO s4edo-5DRto ^SE2: A16toRTecta.A SZ7oSysM77>po5=_7o gOjjs:=us7ysIKA s4wdo k8Hqabsj0delaO y4<geja5O PING-ylO sNpt-ysra1aav#=Ho-2!@Q0acesso HZDCy4gHo-2!@Q0HBo EgO uhFw9;o u2Fw9;V69lvausência 6vz6vx6n%a QY0znSniwma1lTsO 5Xzkinua GYwrHBo EgO 9v.o 9vMinspeI=JO Z8cargp2<cat3o KGKprévia p; no7raISta.prévia p; no7raIStaA SO0rduI/5bo JE~e2y63Ul+O <JX2_6eEu-ILtafXHgD:3inspe;A 9phX2Ao Nmo Locat#Mud=pJH#Mho YribidaAa 2e C^login _e ^7o 7t@4Yha p2aberto. a WporKVa 6agt>i-^1~N1~.Aa 2e C^login _e ^7o 7t. 4Yha p2aberto e CR45 M~. a WporKVa 6agt>i-^desse b.a 9p2exce0Cbytesk6txo8Execute6teZ/Ya qa RdusDS4passe 2e Tfigure B:BYessa qaZT2k_ALjj0-? E8aJo nA1 GMr 5R%nA2a!A2 /iguDa QAs.l.7#Qe 1-353Ge: Qg9^númef(1-3)5cl: Qg9^númef(1-4)5cl: o binzn9q3a /owp5P9TmGsPxTGs. Abra-B3i2Ie Der h2es.a o-w:ElfBdiagnósticos ~A /owp#2Ie o iníciOpQpul7s Q.F4Tfere 3C(_-obti1^)
e3pux:

e3mac:
NmonzI; 6HVUMlugarzsEH; Za hXo @tardezH4tidoemud=a I7ozHPi1I2oCantigazEH: NsalvAVqI0m@aqZPê-lo>bsua opria ka, 4Yroot.q: a mud=a sZqI.q: NNA5J.M6rApple SiliTCat3o bS:
.r615 Eposteriora auYtic7:lo 2faz uc1.; Oyo ganchXteste 8çEa fma 8hglobal--Essa opITe 03c%puxNm<b. Ro pkZqI~.Nm<b. Zy~.G3jZqqBN0f#Bi1s~Bkequip3Gerza0GM<7A RgN#PDR+JE4sbZ8l8N0f#8i1s~8kequip3Gerza0GMGNODDsdt,b.9+JBX^WU4tê-lo lákXI_^nJrYWUvUkXI_^nJHu^opr5eU3H>,C, iassume 1;@CSa-on41Hue PprontBuso2G<LAisso. dkCXBLU.O1w4vficou Z~>s.O sPG2Cmodelo /6!MpSHUp-lamNC+0O sIGUCT_kO0x4^tsO0x-o canalZ+4Pxmam; RcgO3vUO hOt-ASO t-AHre.U38a 1canalZ+o KA slista algiyu3zfb.6zCUlz>Y3W@QaY3%.zI, DUhiQa 7ão.z>ZtotalmtG. efique-ICC.+>ago#mL%.@sGKAI, porRMbibliotecHR4Qbcdasf. BH,e :Tk@:Nr +S@:Nr z(xf)qTEVqTt+o Vqg6tdigQ 9doqAt5qyZrealC2: A16toRTecta.:F>3exibO6pk. Rp<MqjLatY6minuto.LjBWe>d, 1opr5etdUAnodas duas.9J4G<re;0dFEste 54,n0Este 54Nu 16fun5a YcsPW. _Tt3YtAs.4o Iq, Pe z33tf/e ^+. isPagjd30Qq@i4pu5OrI.4o Pe zKOee ^+. isPagjd30Qq@i4pu5OrIc@s4Qin37, 63iL1Rzusa.EstaGFDrgrad>GUFxe!, u./>:=o dfixo G, o =e a>1EV.EstaAinventz0D3zf.O inventz0Dea3+Fus7.1vPrjmembAv1O arrayZw.rnALh.gjnAGA19-Pra19-Pa9.a1V.%aBbsums F7s>.Tr~.b;1YTmux Integrat# u1C@S.rO :_PaMO OWw,/7s1O%aBbsums F7sO OgjM_VMMO Tor :1_P^to3adi5DOeI8:3i2;So 7Ows=%fimPgerDW.3Der h%^vN1s4ema, adi5e o repositS1SSO Z1j2igraváveld;vX9 inBrod;<o inBrodT!o JWBpolíticpp#dLtoRa políticppMJed2PvBEbOjXbOj2;umjmudou :8Wj.jLtoz4qMUXtez4qMAVXcF3te; inspHe J4p.O Y#_YqArgumAo miRoKmThecidaSComU4reiComU0A4reiArqu5^K3DesktopSArqu5^K3TmuxSFlWEsqued0xlShp.A x;fragmAiib/A xWuserinfiib/3usABts nL+SFalKa varix23CL_MGoe8Cw>3a.Hfr7sr7FEi1clugarTo lf7LtdUUn0e @mam: VQ;dia eles buscQViXcm LBn1go. 0nunca reKa sozinhoeijeça boxidQmKarZmRA4oS0ago#mL%, 0;S0.h: VQ;dia 6busca ViXILBn1go. a ijeça boxidQR0KarZmRA4oS0O pn;PW2G,. dk_kw37-s
SOLSTONE_PACK_pt_BR
}
_sol_load_id() {
    _sol_pack_load <<'SOLSTONE_PACK_id'
an 7 j6k0 di1y ynyaq2anguntuk~i  p= men B:t ter p mem dh0:VKkan t<I4j6 d0 dS:7N^/ZO/2F7auasi i> di at _9q2AyP3q3engT<Ui p tmux mhfileF1menyA perh/Wi p=OkNtt<1inili MuN didukRstatus0s:@aiinsN liker treeak0latformalahini 4/ubah Sbatas,QBELjrqvurnalOkerssRiEbarus  percopot3p U sRar!a=, 4wz9m78IdjXiliiapintungatau @rOsunduh 0N4 ihapus ber9y tetap mel3amaA-3ayloadbukentpfv8 jgelesaipemt<Uj@olehpE keant s_aIchecksum m78ia, S1M rq3ituPWq4D1wyI idakaketti adaap;Z darU4Anda,masiuatlalu xJr4r saaU mua p sudah^bercatatZ3;D2. UntukY.mualurmemunt sn pspoi (6)KomponenjgJucap;2UPlai 2Ww~catcsyP3qVh0.J6COhalankomput<lvI seluminyatanalirute _P=1bacagun> dter3bBi,i enE0layanb6 bk5R/a t:k sendiri m; pmacsi  ean4 gap8.lTebkm%0DigestvfZjZmacos,c 4PfNUaksJ3arAE2Kpoa (8bumDLitlMalG1v52AG+=niksa.1=
z0outputhead<!<k8 dapatcocokJ7itaslagiindahJerrQahama alihgagalerifikkomponen. T<TOQ<ziltahanC~jc36CzJb3j=lainjudah7iiksa anyaerimcoba 2Gjsebagai setujulxOmdatAaniHandl UntukRute4idjX d_48N+hkapar3 selB1Okelol sek1%aWK61^iYa/aslKWbykode5tkGQVbHlVGSP!DnH/lszSRG1FDQahTrXkenwr!B#%Hy19enyP0AL#,pPh0IGumJ#4konfisTyn357Formcootstrap penan%0Z2UorZidecar xekstrakH. dahuluupgrade, sehinggBKuerqXstalvalidanifesuk0bhnativeFkcurrjtefak t8da tABuk>rektorerbitlebih#ediarget treep48jaenyPaneksekusalam tautOV mas baruRguk3bagi0Y0m~0 biassk imageNEasAakaniJ phB0 pembF>6Bo; >mkema lihattemukanpFketbrowsPembhandlrmZlagi satuyimptmux0gin3 ms0< mCNOpvatalog macundelI:/2ari  pemI% s^J2 jLi, satuEEagar s!FEorX6<<Uika j=1. Set5. kvQer setPkoordin59_:ke@0eL+V5VAEt0HzRMdixlju15^diri=yhznw (ran:VanXMoEx4X#iZMT<T>7wb2gunB  3) kunceXa@btuuD+U  1)+uvf2E0w^ruminal#:1dalui mY=: ArjK sKMer_cer pyn9keoO3Q2 hv. @i /fkont=x@y=1 I3 poyRvi;aktifCbaca DdHlJhOerharap3 xYsnGip4a2LoF38bCbXNtdua%~8File @i S14f;gathDCommitKanalGNcm sIaftardeteksi konekspinOrNimePuliswati  mzmumapBunIOmQaesponsKformatvbtempat8 buuan, L scatomikUuputusAjadi, li:1)
^@iU+.vah2l6wiXm7zsetelah p>! tenF49waYaHCoup0 wajib7 tab2 >oemv pf pA3rAkatFpd_olstoneesktopambil dHat2er pub;keo7anlembn3634elah0_eluncur keluarecara 6oasAanphembn0Status dup;atabase4rl-sitekturN semuw/EP,R)
N semuw/EP,R,k)
NYQd
  2)YP  2)2PGRPGtPGt8jEocakupHminal,KS tanpaR)
  4)kP_homet4TFse1-Aee~yUg-q8DMoK/o rHEK E.e~yUg-sD#K/sgul.e!ee!9-EfSHi P ,#:+u2 jugaCLK, z7W6QK1c6QK1cL, z~an8Q;pEitKQSemua gH^Y kosongHtinggal!
WeJbi2 tingkcrendahGw3e-3eZ6baiki:.KmFCJInsZp@ r sedAJegAHi =85 muncul_ch;-OguiX1% p@HSeI+:Y, dV8i irak bi1 (Zi>= 2)Reobi1 (Zi>= 2)5Tgab@71+58Ukarakt<iroliY2Qcli scb8f0(sumb<ambigu)k;B^39,g,.,q5!q6. contoh:q7k;B^39,g,.!q5. contoh:q6k11e.klaim0ngus% IQoDS1#^; pNa51.kelola rD.kelola r;5A sQ9 shell1nkgQBXgpoCBXg9=By,jVulindRi8ip tujuW7yxbinV7iJbucruA kerjaPyxJ7idepas<1s4PiJbuA k;kosongjVQM26. Peru^i 0UK xJpEC6akes_an26wjn1t tuju0Daien8jn arsip1s4P.iY1DAU,alin09s^~2dDnFD3Qw6FD3Qb6Fi me-moN<4ftitik moNXb15YpYYX5YX5ay5a6gD0idindRi ruA kerjaPgYg@yus-3YOrwgSYgSJgkAany>u7Aany>:DXCr7q:DXqYqmV%/.< bahwBo%1-<ne7< po%e7sa+7AaWIC3 JsO5;8lZ phgl>DmQ<dP3 ~h2sE/aR2mi73 baris1 m72Cm startup shellW3 ph7mC7AU0+ YsU0+ YfQXb/Qerf6Db1fagDfYfor0Yf/po%fpoCXbYOrwbeQB7b/zanfSYfaPICf4ayf9=fSJfkC2m1VHhadapG+. InsG;O.s2 1VfZkriptografis<XABa.JL znTci oymlink^B@PoinHlLAnggota IR:Array IL1 Cargo.lockLAr!%5N%5K%SUIHk:SGRS:SwIv5A%%0xR>Rv!.RvG  -R:H DS5RE< sGLdi879fHi ke !O (6 . lfCW).-O0. jx0Eerus3eMCSmpa op;,FaUHB.6V0vakes_an26wmhV7ABJbanding3lq DebianA4~du-~H-~J-67b=OnDiharap3bf V8GagalE7RootD tiruantB pVP5~q9LGx:1exSHxbuI1=>. jika4tutupTedihr,HusFort2U6:5~q9-1ga.pY/aR2skema1f4izXB host loopback:e+19C3+198atE+host1A:eKeeZsNik3s^ pen-0QInuupsjy=OsNikMUsn._hS,wI,wxTXM~tr0ch9~vMM7i W:XMi0m7RC;-plfOguiCG3mQapClExYCAda.V tanpa 2P=2V4m7i rD0ycwY;unikcLa<m9udcL@hctfase apGcw2ctarjINHdugaeNDVLMdidat7V8yV (W) OCMdidat++V4@@G3mV;toOF@Tpastikano286VTdRBjEz7W '6'G7W '6'G (Bde3ou#:9han:g)SGPFSumb<loopbackFV8qF=F5C/emEtetapJ4; V.5Yj_p+'6'Y,_p pfan.
5Tt2; Vp4 pFke sanaKH1r dua Upajal0b8fan1BaN+ 61Bln+ 6x^CyQyOQy#2-M9a2m%anMtskemw%MwT7M5I^rMY0B U=MH4 besarMEa!x tMEED0S + pVp%M9aIEyNdapor3!pTb6Ey-_!S poiy-sm2Sm25SmnSm2wmOpyb8ih2<EL2eJeOe#2t: z2-9P:Wb; lihcR82pz:~zHReobi4yPeta mK5NK5KK#5n#K:#KwmO0x2ph2A~,imbo;k<GyKolomG215NG251 lockGymetadata U2Metadata Un>2v!.2vGPVPb; lihcR82zZUJ1V. JxUmodelb13Wgo.  - jo6:H Jo65 jo6/cliEV8qHBGhr7 !uBvM4M<4M1V!4Ttentukan!41,ckdW,at65Adampaui batas4git m9imum5L#Ukuncigc(6)#wkolomO=WI6=LRevisz4LIDHqW0sematMIDHqLlqW,at6lqL~rotokolA harus 1#4tolak% parser skema d_ putih RFC 8785R#.revisz41 (ps8c~ad_ reoW)5Ejadi x+_cP. JgFCJpFKt? jawab1U: Phd0beberapa tahap1 9_ain 200RCHOtu51 'W'L0v'e:/'F>ROtu51 'W'L0v'e'F>q45.nilai5.nilai; Le5alukjabsolut-.e,I7Z6baiki: jA,ert>/qsJI default.BaikDikut8:N.PPL!EwadCPQ.CvCv (Bde3ouThan:9)CIIH~B4-p- maupun+5hZC-.9NgmS4fW.PeritahuanSPeritahuan:1C5i<c4-moN.di 3, d:>owa layar, audio! aktivXRW8mpai 0lpMFV.Setk#setk#s_ satunyatBEHSistem l6%%HSN:P-3T k;lhub@_SGASbD.r#,^^TMrencanaNDTFbDAD;NlonfiR@hXN dhHHPL< merencan>u7PINGFL<SkripFL78h:Hvlu.9es1;m3WKw!@lu.6; /1@Pz^aD=pa1^aD=r+kr+ keti@an8r:8rR8OnLo host zhYnvOnXdRr d;OgRqcIoD.6; /1@fHw2+HDlu7NKHDi,jhnJkd p@0p@pratinjauO;-D0Zb3.pratinjauO;-D0Zb3SGP produk;harus7JL pub;1Tci oymlink^B@PoCnH5/emulih0bk l>GkFhQaBjerNanR7r0xtSLocationCyPer0,KS otur=lBgan>6QWKakungQa3K bi@S ,>. port+JRkXagenZof^iCO<hrW.gan>6QWKakungQa3. bi@S ,>KYaq45Q. port+JRkXagenZof^iCO<,.r71dampaui W byteA4~duJgMTMTFssorAIts9!HusnQsP3z,!orA#ebutTv1bTvD z? jawab11eY1:brA7Y2:!Y2 harus sfKcomponjs.jo6.lion7 1-3LYW7>adas@AkE1-3)L2W7>adas@AkE1-4)L2Wbinerv=FDZ0QySH4EAp;Z:H^. Buka _4ynGQowBemBan.lQv; L4agnostik2PhZ0QIlAkahEyPM/MuXz=le3(6).5:VF9 (dive,7r.)
9F linux:

9Fe:
bTN; Ulf4biarM9bcpB;m3p lagi nuib7kM/emZ09#ib4N5i UlfTZbXpB:Datur0p7lukan8Tsimpan%.FJB8Mls!0-, o!root.%:jZ0bk+L.%:8p7H9b4.Apple SOconKd P@H:
9.4 151;OautjikZvS ad_ bagianCdhRtest seamJ9a kee08globalDOp;,falakuF UlinuxuTz. z6p>2.uTz.mv2.VR=X0=9G0Wjhenal bfj_0ttimjcNj6^ODi84=x tFileV%/5CG;=9G;Wjhenal bfj_;ttimjcNj6VOGTidjifik2q,:9ZA+Gliku>I9I6kMFsanaJVKe.dG^sWIsJVKe.dG^%P2-Iq8DMo7o r24T9K Ed5;2CQsP4F5jlsahal#ebutzkJ9mS4E_Ps2Nmme.e5i Umodel8#OhZC-IEyelesaikan8T9K+!J6N^, jadi WNgbPC.NlZ VPC.JI8czAp;Z:I;Ya+pBsFormatr0V0:vUnduh0:4d3ke luar IO#iD;Ecuum3ses3u_ain.F/:9.5u9LGqL4tujvB93U ~Bg.qL,9, OCU z.qZbkI sepenuh8. PerN7o.^ZsekBDD.d#^mulaiZkarena.pustakw#I6. /76mvbd8~TSd8~T (9b1)TL6TLQU8TtE=gestGTwQyTYjs2han4N:P-3T k;lhub@_4mcZ4ampil3tautan. z6,Q;pEit.h~M7i W+!,~z2-q%t0tduvZAe5/lpX6D5 P,d!P%~Y3PcafR;ser>s^FW.gN.jftxJ~mCd,JFK;83oET. apw0ihCJasuktYUd35TkirimcJL.~MFKt3oET. apw0ihCJasuktYUd35TkirimcJL. jxdcpAM, _ak=pAMKPOsb.ROs ~pmprogram2VImUsacz, sps2C6Kawg,Dan3!PC6.ROs ~xWi d_.F/.D_.G ~B/TF.lBAnggota Ik:Array IBK xk# xBR# xk:0xk1gVGNgV5N5k5l#Lx+>#!.#G  -k: IntegrZVH5kE< sGBAr!,5K,XUIHk:1A,Lx+XGRX:XwIv5,%4ambah3dL#:4ynG, ia _atY3b4akhir,7v9.4dapat38melalujemB sistemW, tambah3repositori 9SDixJ1Tt2MAngp:amanMA t:gamanM:Jntkebij>QpGM:l>J4kebij>zanM#jLyJL JgRJL J1ga/na0l h/42/n:l>^IcdgurZx VKUpC^IcdgurZxtUo2;VGNepenE,n.,bI,bxTXArgumenPalS.PalSSPnSSePnSX%FRSX%yS5%:eSKURL%SpO.URLUfragoHlBSURLUuserinfoHlBSBJVbshell KVari06F9 p@g-bKVfZWlq_9M9M5XpFke tempat8mpa Qpoq%t08d-QdI:0ali sehikeduvauRQmsFlatar belakA.YNDnahJuXulAi; R muXDjal,aat24muXulA.tonp3K-0BDD,ClokZsacK-I:0ali sehiZuRQmsFlatar belakA. R muXDjal,aatY4muXJtonp3K!J6W sudahD9,bW5j,zkJgbphelolaDW
SOLSTONE_PACK_id
}
_sol_load_ja() {
    _sol_pack_load <<'SOLSTONE_PACK_ja'
1が、g,@DAの!a7の1は、に、ジE5パッケfとIhが~で、3ですがJ7イルBのしたの30の3bsolstoneアプリバfGv1ダウンロ;HポーネGを~5するにはEのが0GませんZでKのCj-c。Bbマニフェ@から3Lkのして%<Lないし~署名=デ_Vxそのの0されいZ,@ー:: リリ^に8#。kbできます6レ@リをD_u0をを使を開p~もの。3を8wDンネルストこのまKsた_8移行!ZCは検証しyuのペイロ;2で65Umが含まれ1控え実行tmuxい#ントsてOP4のネイjブ削除セ/=が3N3Bク4がE~にO15J項目CAはを、のQj、GReの2DeQ6jいlTのが返Bージ2しZ選択ティデス@.ックて-ポ,_所有元ではコマ2変更状態3HMj7@Fn0情報journalまま7。ALqaoのコ;をX5起動DIHEW0YiKfgajC4wのクトターFZース必要ームンド完了プラ/K1i^対応何も確認@。O for Es~のf同じ (0)チェlサムのsjFmacののハッシュペアBグ引き継次+cをVfの、Dでo役割Aを: 26zSKMmacos,はし、だけみ
の%のuヘッダーリダイレ@ーの出力展開リビジG接続既存記録0D7をG。_wVAIを5uhC0でMBcーマ0のIPJHtJ2ブoザ問題がqKらインくださいップットラーード形式ア.ューjtート準備A度識別てFに07r9いmに残をLを保シGスのか、を3B0パス7持5っmバイ先に承認CCA8sa+dAは/lYビ96Kイメf1回てtに6@のEでOの;は2まだよりでMを4ステバlのDを.マウGの<R場合8想定未3のwT3KM03!y7WG: gBが5。用の_ミ56vt。4Kf1,4v%UHR0なJqIはTをpM.うMのN+xPW!るOJvw-auのTれば8MzEQNて0rB取得元置き換え認識%Byベ^6!n=グレ;4Fの付属IMキテクD^お試し-desktopールャーありョンコン一致無効Gフォ済9アーアンある読み取を^失敗Dd。上にR付け利用反映サーF。QSあとスキ作成新しいせaをPれータ経路XItZ4。ためのIラウ受け解決F#iHAをハ2:すでにkの8デhセク8公開照会!lm。n付きHかりC5fけることちらがrしaを指ログメニ>元に戻入れP押す7L6JQ1W6@qbW2sNO#Rn:の場所1～、3いたがlし#がJっ1て、と、に0GのコはIは6の!を3のYを0キーのNNをpソ^をMシェルホ@ポ_一覧不X中2以上Y使え使用座標意図的操作更新権限現在最新自身要求^設定調べ53Kjg087はCのAがBM047gB-5Tに: O8P1%284K4dVWi肢QH6KV前9iKMo9bIの6P4がFのg使NShITがiKnH,MpH2。N=5りxqbで  3) c1YビSzUPF#m、X0 2+  1) SH/T。U9VQをd5Qプはこ;NJL:は1u2w5E732つ目Vjおk.Faでct~すmGUfのg9'0'は。-0とすべてでO0<によるがZHアドレカタ@みに8: バ2ルミ/H今Aのy同時に固定値外>H書き込め自動Q53がWB1hsCBQパ6kG: 0 g6Ou (R: +可能に5WoDXFC5iH5I名1生成元e-d56LタイムWにp^ah<のEl、Q: 0)
のアカウGでをアトミlにX5シンボリlP「デGSK」をGEKPをdd_gOO「A」タブナルディファHピ>_みのもう一リンまたチャ正しくcurrent選ん見つ_ゲ/Iに1スクランGで-いるなりられヘル通常スをがあツリを残中断完全応答重複A方xobDLいでLチEのiCブ_@ラ.1PれるJ#EO=;l (A、k)
O=;l (A、k、E)
O<とI
  2) <のa  2) 4aHiaH0aH0み (uを含み、i有無は問t)
  4) Xa6DWホ1%YU@0UqKn2Bg@F,VB1A3lが残るU5VdKn2Bg@F,Qp代わりに1SUv2wgUv2w2q!Bqo.v30W4BもtF:G12/き、3:GNY3:bEu0 2M1分以内にeqP/き、3_-l3m空のeが0E~
kO8低レベルのAf.H。次Qc,12。F<q;v4。Zua別の4L10S!fロl7持H3cが現れ~。74SO4はA0T=IT: <、IhHトラ@Wz (2d)hiz (2d)7X3Fとv指定27に制御文字はeZxとcliはv32 (VTいまいG)3V;RaT、F、Q、rC6。例v73V;RaT、F、QCr。例v6732WTukとBLの両方の対象になHT0はtw8pe;PhT~はBGT~はkG79cX3パ9構文Bv171z179保護^~用%TTL先>!Gナリb>6ワークスペ^Tzを置く%>4LMQをg解除5kE空Tを破棄5nSj4sj=q次の方法.FQZB。!S%エ:^XB7V内容Jで名前NたhHh54LMMカイブをhsn2に35SLぐ前9NLピーVf<7/X/-/Sをg56gポ,トU@UZzEZ0Z0w0w、rのl06ワークスペ^7護5e,JNN,jKe,Zd,zのd,kT,##5Yを#57<Y<e<7rsI<。n0E:fke-.kのn-.6sfkOf3Kz9z2Sbな794%n947の各Q9#L%g^cv9Xの-Ig、4M行967979eGEeGEvUuをgn2に~5@を配置5JTbUeUZPりUnをg7UjKeU6J~す~が5JgZdUkのAbUwMzUzUzのdUkTUhMIV,wと照合sZewPd@をyav暗号n4に通りayL:6FDはr12管理V2:vGiuzi~メンバーai~配列HiCargo.lockz8uT8l;;Eso;/;a;9sD;r48ni=i<  - C+k.C^iV+Lt6QOはbにZoF (0XZ古いQG)<F>定KiそれNずにuQDVJmのwが3syS6SATにエ:^XBnSHDebianJQの比較:J%検出:6.G6.:hK!ーに.0が-ZpPケー8sY6SA4Mxテ@tBル_Y#J0ywC。v;,v;Rg今開D%でvd閉じたiM,別x4うx4ZRで転送c:#J0EA9。#3%g^c7I.えるのはループdYZq3g0chス2e3のScchス2e7YMHt: gvをX@hUさせ~kのOVhにWm3;3先bRXがRmXD1bのRR1bhNE~oNi!。kのPは4S!。再試行@6とCc4!6<1bh4Jo8R0Gt9一意なeDt1予定^Jt17bCtbの段階Ht^hyA.jと異8hJw1候補0とI=hyQ.候補のFZbGh094bD。6cl2oかどうかを確定2_oについIhMo4プ@ラム=5TのijJTのijJ (_を省くxMQ<v3)63#ループdの3#JQ#>#v@oはPの中で行Zv=「Pケー8」Kルダ:j<に~。
7にyZ。PをSX8そこへ移動c2つLがvDslようにVmK各Sの8K各SのhK!3^;:vgZv1nbUfxN9nの4が残っSNのwTN9一意なmNgI:N1kW:Nが大きすぎ#5=5R3MGTNに>DFが示す3NWと異8FDQb3vD99T9/99%Im4XなOAF-!ーCz:zgZz-!fxzが指す先D!b#!Ddg=c:#:W1J4h最小iH/Iの6表T/lxx/xax9%Im/n479c2B>コt>フィDド0T>wT>ロlIz>メタy>メタy/4=4<4MDdg=d+P0#モデルLNしなかったiH2 FM  - x+A.x/cli^Jm=mQQhSKu_S8_su_WW=5WWzOqのg1ogCfrが最大桁数を超え1frHfにZKSBEfに必須のフィDドmO>1o>CO>HfS6最小iH>SID1組み込9wC>SIDH>3ogC>=OプロトコルWは1mf1RFC 8785wの許可リ@のパーYに拒否BEfx6i0d (lcはi2)4cがW!なくO~。ua!Fか？ n8答えm: #E複数回のeC200以外の+E eTCEKk元r '2'1jsるw'F:Q'CTQEKk元r '2'1jsるw'F'Cp値Yp値Y。2を参照cp%の絶対DY7 2WFY1_<qpQNずにSuはデKルトのk.Zも次の手順: P4ExPA別xの4KPUVy7st7st (_を省くxM: 0。<T)8!るh7_#も31zAgは7L92L!N5お知らせRお知らせ: -3m1Qはg^you,でオンにVまE,画面、音声、iアクjビjのいずれもp取りZ。上の+上の+OのSxど;か1つYOはオペレーjングシcム0TC,4がPUR0Zでjo3がIHtR++BIY+の計画.用5+ML6EM7b=26SMw1J%ーがy計画A%fPINGA%fKリプトが0に-ZYhJiWMkY。2+t^試すAdJi:。3qdr%:Nr%d0Nhcse~「3なし」Qe~we~ge6e1_Ye6Z<R6eV6で82eiCは3^yGBL:。3qd2s^2sを8qる0<67b:JqJnプレビ>Nm<プレビ>;7r@本番の63は0m!D0はr12管理V2:7Gz復旧N9qPるよう97とCc4!のeQにLocationdDeでI3オーソリjをrVW禁止HF7と2Vx3ユーザー名とpスに4Iqu/DyにdbのZ/JxエfェG1aの%gjBo7と2Vx3ユーザー名とpスに4m。qu/Dy、e4rObのZ/JxエfェG1q%gjBo6Yが2Gトを超え1J%検出:続/W続/WO/人0u+q-指定Xq人0JMcD0#_++Fか？ n8答えmw1Cに-含めるW2w2Caw2CW8components.x.versionとDmB3Wk<のr-番号 (B3) ak4r-番号 (B4) ak4r1Lに使う、5GナリN_-Om_yP+P/いIvYoU取F。1iAd診断=c1LAPMと-をc.mE。#rがIh (jv3、実際v4)
linuxtO:

mactO:
!s元A5HNY1HwG^8+cN残+1ML!m1以前LはL5N1L: %p7存5V。1prootpなく、自分0AV: u81はY6。VR2TWのOWApple SiliconYOJq:
OWW 15以降Y6認証Auは0一部oCWテ@t差し込み口1B全体のjをhUさせ~qオプ8はlinuxLにZe#%/けad:PO%/けadqMkPは0p6V+9Vs0子RVnチ1RVnID<Sの97rsI8,wn:。m+9ms0子Rmnチ1RmnID<6S0!なかったMfT<UGv3>>2.H。_>のyにpF 1D#3>2とjkopF 1D#3>Ancでk,VB2NてASuLぐU5Vd3K3済みEすぐにe#1Xq:fd+P2qQDXC5d4u8knb=。UtF1モデルLD。Agは7L93pNt、Mv3Ktw2Lyc,6hyc8lの>.FyはzopそれぞれのP/4ISEehIS1I^>の外にeB6rJa9I以外WBQ12BywC。2X用G1pはF用o2.pZbo283N9H88d28今後,Qsyu8Yr-C%ライブラリがtt0。83tP#,tLげaR,tLげa (終了+0)aNCawlC7QJのlH7QにMlDa実体のO%:ZP4がPUR0Zでjo次9uNjPを表示d1分以内9eqPO0rxAncnbOがFyqMど;もrh<Uqz,82SNを~f7Xf<zXScwUこれまでどおり8動作5FPQqでB。r3Y!XA651元で待機中W8r通じてAに入り、^l;は0Ey!XA651元で待機中W8r通じてAに入り、^l;は0EyIがYKHいliAが使ってNAとK5pで8h4プ@ラムbClLbpM4uV53先、R、4Q>定j使F。px0JIaD。prJIaはfCXuzX~メンバーaX~配列H;;/;aXFのnX.zX.lXKlXsJyのFCX=X<  - E+のE連携.E^XV+LtjのuT==Eso=JyのFC=/=a=9sDjr40にr追加.:vp4p9末尾に-Vて開lRXoシcムの=デー_QU取るxOのリポジトリを追加cRzを置く%0にyZR安全pl.eBR安全plIBU#USPポリシーHUがbGRPポリシーDU-パ9xzeize019+13の前に変わり~+^+がbG未pのC1kLC未pのCに6VkLD。8qmO;-がRm-D5引数Y5iY5TY5ITYkがcAYEがcAYc0qcURLIY8;URL9f%フラグメGBRURL9f%userinfoBR_XでP/WRf932のバリアGmO@!bd_が_n所定Aに移動!S,n3lEMrh<Aと,z1日にR、b=Ydグo2で35x勝手に再-VW~。b8次にx-Kとき4われyオフに.RK今後,Euos#RUz1日にR、b=Ydグo2で35b8次にx-Kとき4われyオフに.RK2EuoB1Xfd+LBマネfE
SOLSTONE_PACK_ja
}
_sol_load_ko() {
    _sol_pack_load <<'SOLSTONE_PACK_ko'
이 을 를 에 가 p1T 의 설치N u 은 는 한 H못CT7Z 하^7~제거로 E  저널없Y된 7지~못Cl 1qk으K0O0lN습iM1파일합i과  #kD다운90A내Z니다기록선택M2O 요소0U검증:M8 D j실행qrv앱U  nIr하CsolstoneH않Y버전V 사용cM!플랫폼M3옵션 88s3X해 p2. 그 지 세요매니페L릴리스sH상태서명S 1+K2됩i주소1r07했Y확인다음하w업B트면 옮기ZM!p2F 시작에G페이9N7H.s+2yx.tmux8터리 수 있C 0 N할W4lNPo의Gqz번들aO8P앱1 rQ42.mac 역할연결 V0p UQ7tWC에서z 려면었Y명령있Y필요포인터다시  a경로설정10Du-되P방식M4 새넘겨받하d2r ,t!J 목록승인응답찾R코드01jEr,a1CPbVc. Y75JYd값1 T-YIA3an5스트일치~않Y구성~않되x기 데m톱준비것By1H않현재%t와 없C이제결과물거나Xd #vO4p체크섬지만만들R서비스페어링^.  k기4 중은G%존m2에C1D%qVsmacosWo2기존만
에Y G야 b작업트4하나헤더N17c#0Fx91 b. t0z.인 d032x7nBe4f:i, bQw <I스키마- 문제2/D4 k G 하~어 네이티브vfor U변경PUO이미 정보도구0w. 위e-z채널V%(.)EE다bL는G또는실패완료형식Q8+N01마소유있으H8D/V읽R읽1수 827X%시도:e브라우저아직 디m N지고, 끝나더>되었들어또C며, 마치압축 '예상완전은S금 터미널허용호LT31sZ74z할 T. 1W4D3남3eD번9앱3!D9JYa06mWaQ. u1t3vcq있N:4;f76gx. e2c0i8ki;qUl,f7skhDHoFG0= j^11_P내용쓸WO >rEjournal마운트아키텍처업그레F진행pT<NI~베이스F= #9h 사F카desktop로그프j램올바르스크항목았Y!b되ITE된G지원초R식별CQ. LMJEw,링크대상1보3속f한Gv#자리해결4SFY7uV공개섹션조회출력B터4PPgR3같은 리계정누르먼저메뉴비전여m위치848션kPFI게 VG8. 친 ZSaCeN !2일반+/ 포같B검사관리긴 L데 p되c로운릅i리C모든방법다 도 심볼릭 !열I이전만 스킴이l인~자체좌표최신커밋X용 트20zTA1%Z: Dg0있어1y2열3있1k283KH. IdK고2V3RB09y6Qt7Arc같9m6J, SyVdufD9sn-df 9u034g의nGgu+1: v,b5c;QuO 3~gdh151P2ha!2h3J  3) R7L6U2@cm앱G,   1) ,s:ZM2.3H기2;0vJj.A;3x4수락y 이상1kHnb:f치2@:fIqA384VA3BOD#EfLpM LPeQ3뒤 oH0d!1지정2j5ZSw6/tvhYlXNTKUND건너뛰고정값그대K두두 번째밖1L킵i소스 요청DI보조nsJ하FjB스스KGH+JD, #:Z)
_SH 이름0생성^J앱 7Az199탭U 런타임만:FG키25^: 원자적VW기Rl1k=lM만드^.패키디렉로드컴퓨터데이잘못아닙i반영이드하고처리다른  가능되돌가리그런반환중단중복하R전gjW %<6도움말I@4K리R위DU~Yw(N_)
U~Yw(N_, U)
U4cu
  2) 4#  2)Z#NS#Nu#Nu만(/O함_ub없어b됨)
  4) U#U=L홈pgr.G+@QKhL ^@nVJPUn=해Z1j1SJQ@QKhL ^@7FUl<r.M2<r.S그Z7m!d+L2p3gt9Q도pj뒤M12 9w고 6j뒤zG6j뒤 8zT1분 안3JAL연 L6eY s8C빈 x이Z1o
! 98C저수준 9uO6_LyGHWT>..I/ Zp4. sUrlI-:가>v잠금1점유Gz8y동안Gn0생겼Y. 교체Mv-qb20~mm: 4, uE규약ds0(2e !)E리8s0(2e !)6/-Z@/c함께 X6값t제I문자2XZccliC동시38g(<모호성)6j8할wf>,.,=,M5 ZM6. 예p76j8할wf>,.,= ZM5. 예p6@중 /2kH84%<cI< 모두+D것V표시8848E. cC새Vw18!8C%b8C%db6값3t셸 y경K구문pFJ5g25Y15<보호PTp2js8_Ay= RpyU7- 공간1jEVyoss2a 해제E비IXa1버리R6Jf=oE. ou_ LZ1쓴 vKqfE1오류4RDv6#9XK이름0정해지Cn풀Ros#9풀R.zNLE;@R전3;사본%관ET6A@6qY@6J Y@V2aEFa 지점A3A3>rE>Y>Y6rYLNrYU7- 공간%호Ex^IJj^새+Ix^3:2WE:2Wa^:2@Eq2@Ek5q2kxy6MAk.6#4없음18!^285! #285628d0>8bPYvT;l<미b OSPg2표시y#S9Odv:SW0RHFeS셸 M+ANd줄v6OSgS32유지E32유지EFe~YVFzNir31T n두RImjAxAx 읽기~#,Fg~새+IxAFk,T2Ek,F3:~d09rA6r >AYAE:~aA;AVZ대조=oE. vV 1zQ31쓰R암호화 o1통과E5mLTFXd^4있7-0Ryc0F59CgCKC 배열X5Cargo.lock XbIKSI6FF2KtFCFKF2cWFG.I4eS+1e5B  - iA5(n: i^5<m6szBvVd으로만+b(.d은ld 미만입i)T@/x했다면, _/ 없nrs=l 1zQf6f!1오류4RDv6fpDebian I#1비교TM것i감지TFR09FRBw#1푼puGR15Ln애플리케이션 fu,56AfE;-L테LnI루트gz Qd7VJ.: !기W: !기52방.열린 khmq2닫았다H2WJuGoKP포o포워딩H:z Qd7없d N.:zEW0RH6gB루프백 ;에f:8K63 6l, 4D9p33 fpG3 6M23N;KJEu주입Pa%mJy중3주입POB8.qV5FqSKFqSOFt<nQFt ct에>gO4t~%oA교체P! 앱BOoAouKcrrHoQKB있i Rh9QYn+bD3고유DxW;k의도D9;kOj,;sr 단계bD-;sb4+c다WKhsf가G후보ZMyD의l1후보.d보av롭Y;33-jW. Kr#-7git;G o J이번+3쓸W있는~DEBm k: '.'Bm k: '.' (72-92>; kwp3)BU 35B루프백 95B25BH56앱0Np. GC앱 안A이루어집i.+aX응용np05'.'wBk지3O.
<X. i0ElA그곳VI^두F동시3s;FyT0A/씩 DyT0a7#1/씩 푸CTqiN/JlO5j %;CEo0jE;B20tN값0/f있N~lXa/~%8용/~너무 큽iClPB=jeCtn y- 5jeCH0jE/0보고y=;#c다W/W# %y5Ohh:hCh5aW5;,히 y/0e속DVJPeCwPJlOP5e속D%;P5L키C#W9~M9BucWuH10M17=9P최소 E리8X9J+ 맵0S91666C6K65aW59149O3tc@@m91d필드:@6@잠.Xb@메타~@메타~Ce9a1e9B9:0ucWu#DL같qQ. 모델FuP았다H6l@Vl  - ZA9(n: Z/cli^l 2Xld 4<,f1dV2d;f1dx^ExG#.B2 k4=kJ0G0최대 자릿수2초과b0GX03PP키@V05필드4O5BH0=T,BHXB최소rlXBC키 ID4내장P.,BC키 IDbB-1=kJB2XB프로토콜dB1이어,RFC 8785 B : 2 구문 분석o02거부CV0tUlG이상q(Xrl>)oy중NJ+a없FAUrlA시겠습니까?GJ중A답H: zA여러 번3Cwd 4 64200/51권D주체G%2'w0i m3+D.%3:4'z1권D주체G%2'w0+D.%3'z(mp4)!값q!값q. +!V7절대^gTS/에는@P4!하i 5I/F= /1빼m그러HU0기본값인Sb.PL단계: 2Ag<;찾d, J<PlM넣1수 ^QyQy(72-92:Z; kw>)c할:Ps5Tl,M3~hAJM.SiUs하H>마칩i.안내5안내:GL했7s4여전히 ae.gAuB화면, 오디오, 5활동1앱A켤 때까~받N.위 DE위 DEz1fL둘p /gzq운영체제20y20H찾t3 5Ho8.3;B35IwP 3qIy 계획6a없xIy03UFOj1fAtfx는>f49>이Gs계획1세우R> PING aLAA> m립o55q cI-%권한q.SwDLo0I-%0. 80%D1H%한GsnHUt2NC,'없음' 4<,f<,_<>00;7q<,> c>1fAtx0%6k여전히pI<%0. 80E3-E2L~Q해,KFOpCwC1 2C4미리보o8T미리보o8x프로덕션r73CE=아,5=^sN 있i -0Ryc0g49T; 복구4b되DQa있도록 OZrrHq받BX 43Location :4OXAg이나 ;2바꿀WO6및SX6@j04c92넣t_/1d두m:O.hg7에e.J7kof칠W^6및SX6@j04c92넣으m_/1d둔 채 JuM45 929:O.hg7에e._kof칠W^64h바이o초과bM것i감지Tbbz6할 사람7mU=_,G/xG_사람7mk2-H같qO0Iw하시겠습니까?GJ중A답HB 1Y%값0h안 8B 2YN값WB 2Y7#Bcomponents.Z.version 값=아,1~3pAk_, 44번호KQ_(1~3), N4번호KQ_(1~4), N4eR을GFJ3+gesJCemLC. idh고+2받으^.6F-!O진단O2DHFkSF-/M1-xV.6불M> (+., 실제=)
linuxnz:

macnz:
A~못=원래 X/x7rID나중3c2%27/x. Io3U<옮겼7e:S7Ic: !D-1저장EADI9root4아닌 본0mn1lAc: 8CrI기2+g.ADLAj52xAz6LApple SiliconqvC1 2:
ztx 15eq6인증!/Bu3포함e. if테L o 지점AI전체>+침1강제Ka시켰Y_/Blinux:에f적용8qwRO:M여^.qwROVlTuC5앱HP6 4XPf v자4wPE팀QPE신원yV74X6M7V7a/.G6 4XGf v자4wGE팀QGE신원yeuH못=n0R>ITp3e-T1따W. _T3/w.UPQTe-mK8e. GF.UPQTeB9jrV8AnVJPSjn=해Z1지.Xb@BLJHTT;Z08q+_T4w7n0_사실18R DL2SUs해 jQ9U0!9oy.NB8wi 모델FuDhAJM. m!wZSV2. M EM3~e8U.SiOSrBiJ!SrBX H6bS_GL각 i여^mf3C<mf43PH 밖VXQfNs7아닌 것p>.12 kVJ.GQ는l용이t7는.용입i.gxYQ의l17보av롭Y.Gk,히:되D6S~DQb GQC78.uBg<Mg. 앱5라이브러리48E.. qZ>. iLPO47@R547@R(종료 6Z)D=t,p7 j,pn jXpNjWD=실제p0s20H찾t3 5Ho8.s8z=L_#1분 안3JA_L여^.6Z39jrVi:Zu, 4어느 쪽bL!I+T; nh<t1K려 놓R64Q2RT~4H@P았으zh은lA전=0작동b.@2= w=oQB8T7앱V옮S7J_K<기다리CUB통=h3x가zx갈9Ug1Y.<옮S7J_K<기다리CUB통=h3x가zx갈9Ug1Y. 4rl;았으HK4+yNclb.7Ch9k1og. X:2oFZ<9U6Tt<q,, n, 9#xQ7%sa 2W.7xYsa 2H.DgDKD 배열X##C#Kvh 4vRgvR76v16eDn4^h,eva1evB  - UAv통합 (n: U^v<m- KSII2KtIn4^h,ICIKI2cW-G.g3B추가L2:h9h79 끝N,2붙여 9보통-9입i.시스템+nG2받으9v저장소2추가H5EV3X5c안전WBR^@c안전WB#pZM;<F정책XZ,!cF정책WZ0dD경K;E,4%E,4N58Q에>v5바뀌xFv3-Fv5,!ONkd인:JONQZMyd인FO. L~QHKJ48.FJ SKFJ SO알9인수5알9q<5인식aam5인식aamm5SAtb5UAtb5tW는ZKtURL g5c48.URL3:;C프래그먼.z5URL3:;C+자O@50셸A앱6F50에.용Smd변형W>JuoQ둘 a556i제.KIRn7j0aN이므K4L!Thcu_하루33>^G백그라운드A8_h0저절K%M되C일B없으zE3%M_때>1MH끄w5b hB지.Xb785h_하루33>^G백그라운드A8_E3h0M_때>1MH끄w5~hh<_bGw74;RR DLiOIR자 +
SOLSTONE_PACK_ko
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
        en-US|es-419|de|it|te|th|hi|my|zh-Hans|fr|pt-BR|id|ja|ko) ;;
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
            report_exit "refusal" "unknown-argument" "$(solstone_msg 466 "$OPT_ROUTE")"
            ;;
    esac
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] && [ "$OPT_ROUTE" != tree ] && ! package_tools_faked; then
        for package_tool in $(package_route_tools); do
            command -v "$package_tool" >/dev/null 2>&1 \
                || report_exit refusal missing-package-tool "$(solstone_msg 278 "--route" "$OPT_ROUTE" "$package_tool" "--route")"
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

    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json" "$manifest_file" 4194304 "$(solstone_msg 321)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json" "$manifest_file" "$RESOLVED_VERSION"
    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json.minisig" "$manifest_sig" 16384 "$(solstone_msg 322)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json.minisig" "$manifest_sig"

    verify_minisign_signature "$manifest_file" "$manifest_sig" "$PLATFORM_PUBKEY"

    manifest_dir="${SCRATCH_DIR}/manifest"
    mkdir -p "$manifest_dir"

    awk_stderr="${SCRATCH_DIR}/awk.err"
    if ! awk -v schema_mode=platform -v out_dir="$manifest_dir" -f "${SCRATCH_DIR}/parse_manifest.awk" "$manifest_file" 2>"$awk_stderr"; then
        awk_err_msg=$(head -n 1 "$awk_stderr" | tr -d '\r\n')
        case "$awk_err_msg" in
            *duplicate-key*)
                report_exit "refusal" "duplicate-key" "$(solstone_msg 258 "$awk_err_msg")"
                ;;
            *)
                report_exit "refusal" "schema-invalid" "$(solstone_msg 268 "$awk_err_msg")"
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
            solstone_msg 364
            solstone_msg 247 "$(cat "${manifest_dir}/components/journal/version" 2>/dev/null || echo "")"
            solstone_msg 136 "$(cat "${manifest_dir}/components/desktop/version" 2>/dev/null || echo "")"
            if [ "$catalogue_has_tmux" -eq 1 ]; then
                solstone_msg 434 "$(cat "${manifest_dir}/components/tmux/version" 2>/dev/null || echo "")"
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
                log_info "$(solstone_msg 286 "$notice_msg")"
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
                            report_exit "refusal" "desktop-aarch64" "$(solstone_msg 372 "$HOST_ARCH")"
                        fi
                        ;;
                    tmux)
                        if [ "$catalogue_has_tmux" -eq 0 ] && [ "$OPT_UPGRADE" -eq 0 ] && [ "$OPT_UNINSTALL" -eq 0 ]; then
                            report_exit "refusal" "invalid-selection" "$(solstone_msg 367)"
                        fi
                        ;;
                    *)
                        report_exit "refusal" "unknown-component" "$(solstone_msg 467 "$c")"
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
            [ -n "$SELECTED_COMPONENTS" ] || report_exit refusal missing-value "$(solstone_msg 275 "--components")"
            ;;
    esac
    fi

    case " $SELECTED_COMPONENTS " in
        *" journal "*|*" cli "*)
            if standalone_receipt_present && ! tree_receipt_records_journal; then
                if [ "$OPT_UNINSTALL" -eq 1 ]; then
                    report_exit refusal standalone-install "$(solstone_msg 386 "$STANDALONE_PREFIX" "--upgrade")"
                fi
                sel_role=journal
                case " $SELECTED_COMPONENTS " in *" cli "*) sel_role=cli ;; esac
                detect_standalone_journal "$sel_role"
            elif standalone_receipt_present && [ "${JOURNAL_PREFIX:-$OPT_PREFIX}" != "$STANDALONE_PREFIX" ] && [ "$OPT_PREFIX" != "$STANDALONE_PREFIX" ]; then
                report_exit refusal standalone-install "$(solstone_msg 412 "$STANDALONE_PREFIX" "https://github.com/solpbc/solstone/blob/main/INSTALL.md")"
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
            report_exit "refusal" "incomplete-variants" "$(solstone_msg 477 "${check_var}" "${comp}" "${HOST_ARCH}")"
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
            report_exit "refusal" "pin-mismatch" "$(solstone_msg 274 "verifier_id" "$actual_verifier_id" "$expected_verifier_id" "$comp")"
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
        report_exit "success" "dry-run-completed" "$(solstone_msg 324)"
    fi

    handle_tmux_move

    if [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        if [ "$TEST_SEAM" -eq 0 ]; then
            for package_tool in $(package_route_tools); do
                command -v "$package_tool" >/dev/null 2>&1 || report_exit refusal missing-package-tool "$(solstone_msg 317 "$package_tool")"
            done
            if [ "$(id -u)" -eq 0 ]; then
                for root_pkg_c in $PACKAGE_SELECTED_COMPONENTS; do
                    case "$root_pkg_c" in
                        journal|desktop|tmux)
                            [ "$(component_no_start "$root_pkg_c")" -eq 1 ] \
                                || report_exit refusal user-session-required "$(solstone_msg 337 "--no-start")"
                            ;;
                    esac
                done
            fi
        fi
    fi
    init_bundled_runtime
    [ -z "$PACKAGE_SELECTED_COMPONENTS" ] || init_package_helper
    acquire_installer_locks
    preflight_journal_downgrade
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
    enable_automatic_updates

    report_exit "success" "${MOVE_ROOT_CODE:-installed}" "${MOVE_ROOT_MESSAGE:-$(solstone_msg 20)}"
}

main "$@"
}
