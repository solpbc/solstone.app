#!/bin/sh
{
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc


INSTALLER_REVISION=40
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
  --no-auto-update     linux: leave daily updates off for a new app or journal in your home folder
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
an existing journal installation uses the low-level journal bootstrap; update it with 1 21 2, and 3. Nothing was changed. To fix: 4, then run the installer again.Another platform installation holds the tree lock at 11 appeared during installation; nothing was replacedArchitecture 1 is not supported by Solstone platformAvailable mac components: journal app, solstone appBootstrap contract version 1 is unsupported (requires >= 2)Bootstrap revision 1 is unsupported (requires >= 2)1 cannot be combined with 2 or 31 cannot contain control charactersCannot install both journal and cli simultaneously (source ambiguous)choose what to install with 1 2, 3, 4, 5, or 6. for example: 7choose what to install with 1 2, 3, 4, or 5. for example: 6choose 1 or 2Component 1 is claimed by both tree and package routesComponent 1 is not installed; upgrade installs nothing newComponent 1 is package-ownedComponent 1 is tree-owned1 contains unsupported shell or path syntaxCould not atomically publish current pointer for 1Could not atomically publish public pointer for 1Could not atomically publish the tree install receiptCould not create a protected staging directory in 1Could not create component destination 1Could not create public binary directory 1Could not create the installer workspaceCould not create tree receipt directory 1Could not detach the verified 1 disk imageCould not discard empty tree uninstall receiptCould not download and verify 1. Check your connection or 2, then retry.could not download from 1; check any error above and try againCould not extract 1 into its content-addressed destinationCould not extract the verified 1 archive.Could not install 1 in 2Could not keep a copy of the install receipt before taking over the journal. Nothing was changed.Could not make 1 executableCould not make the 1 install handler executableCould not make the 1 uninstall handler executableCould not mount the downloaded 1 disk imageCould not prepare a mount point for 1could not prepare installer runtimeCould not preserve package receipt sectioncould not preserve package receipt section for 1Could not preserve package receipt section for 1Could not preserve the 1 receipt sectionCould not preserve the unchanged 1 receipt sectionCould not protect the installer workspaceCould not publish package receiptCould not publish package uninstall receiptcould not publish refreshed package receiptCould not publish the package receipt headerCould not publish the tree receipt headerCould not publish tree uninstall receiptCould not query package 1Could not query package identity for 1Could not read 1Could not read package identity for 1Could not read package receiptCould not read the files the 1 package installed.Could not record absent pointer 1Could not record existing path 1Could not record existing pointer 1could not record 1 stateCould not record the pending journal installCould not remove completed tree receipt1; could not remove incomplete payload at 2Could not remove journal ownership pointersCould not remove journal payload versionscould not remove package 1; check any output aboveCould not remove the 1 current pointerCould not remove the journal's 1 lines from your shell startup filesCould not remove the 1 payloadCould not remove the 1 public pointerCould not retain package receipt statecould not retain package receipt stateCould not stage current pointer for 1could not stage handler rollback stateCould not stage 1 in 2could not stage installer runtimeCould not stage package component receiptCould not stage package receiptCould not stage package receipt readCould not stage pointer rollback stateCould not stage public pointer for 1could not stage refreshed package receiptcould not stage service rollback for 1could not stage service rollback stateCould not stage the package receipt headerCould not stage the pending journal receiptCould not stage the 1 receipt sectionCould not stage the tree install receiptCould not stage the tree receipt headerCould not stage tree uninstall receiptCould not verify the installed 1 files against the signed release. Install a newer release.could not write installer runtimeCryptographic verification failed for 11 is required to install the mac appsCurrent path for 1 exists but is not a platform-managed symlinkCurrent pointer for 1 does not match its receiptDesktop artifact digest is invalidDesktop artifact member is missing 1Desktop artifacts array is invalidthe installer couldn't confirm that daily updates are on. to turn them on, run 1the solstone app checks for updates once a day and installs them in the background. to turn this off, run 1Desktop Cargo.lock digest is invalidDesktop native artifact does not match the selected platform entryDesktop native identity does not match the selected platform entrydesktop native manifestDesktop native manifest contains duplicate selected artifactsDesktop native manifest is invalid (1)Desktop native manifest is missing 1Desktop native manifest is missing the selected artifactDesktop native manifest 1 is unsupporteddesktop native signaturethe installer couldn't confirm the last copy of the app. to reinstall the app first, use 1. if that fails, visit support.solstone.app.Desktop selected filename does not match its producer routeDesktop selected route is invalid  - desktop: Solstone Desktop (role: desktop, version: 1)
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
de el la El 1o 0ar no se c que %a d1un -e 2Olen K al 7Olcones  0os ó La ci1o C+2venta 2su a 0#Q61091 4deso CTluna 62: 4C-estdo Valizlo 2ta appadatu Torlas U13lNproop5d0recib~o tmux~operdUCistrFXZcomma %5Ue er enlace 78a 1WVda w7DGYre7ere quiW0Hke tiene , T50 s 0ke C28cambieNlado 41;r.te 5BB4G1Ad#dVuQuadXbleárbol licinicinativ#lRo N0to queADtra#3ZdoD0d@W=Tos+abre ah4:rAl KA%o 1FaobcZCc5gkionTlaparariverpaquetmancionsY/ble ^o >YmXcaQOn3M2TartefQRNdkinle_ada O1Upmaz, the sin sta 2Yka es.<o H1, .o q w ZdaBXGdasta8puifiactarchiva <qMcargminter8%kmke 82ao directori-etenárbolincorrectoE9(c)a 9<g4D7t81adoc; revisarribaa, a xUe. Ial, P9existas a. veza a c. -esB1PDB=^9islaB>NIk4qp3hashGantK82Qimaqdisco ón No ador7Lor ponplapretori%efirregruptZ. 7Xpia Para 04L0solo b@faBmint5BdYAYQ0luego serviciv7ioIectO2mac CEG28WAgelige canIesg=ca oia DenKtro.aa GCf3=si y US7-, JXZZlif6hY5,/6Cs2coHwr 12coHTXF0GTrlt: vZ8ma , WnTA:a anWiorYa H+c3u9di+.PkkáUtafalpciónl=9BidUuelve a ^56idad:ad7n<bTFvincu7Oedirechay Dmpade. HI_4nindiKservUón-Le+VD@0AEl;) Lmacos hace 2Botrmarlaa 1instála1C8fdida1;24CCKYar9oece 2j9h3<. ,G49L3hGoF:GWF%YJy 2V=>R3//Lrol a7U5x1fallZxRegveNd5ypiY0Ea:5^FbktodavxK!v7.hr3, ANk1Falppqres6KNdeja yAzma-zo :reci<a 04!FcreZsigue naveg3segunllanz3 #bocódigo tJreem7zdktop3m9+8corrij0yX>rinN,siejec7coinciválielec4Xescri9,Pco.<6VvKfiguraQpletUrWUEclle 2dis6iKsulpjarloeron genM7pu5b, 1EcFpubZ/Wía arran2lC<apro7EanlnA^hiPUoSamás .ej~nuevsali2éEo BinkKO9Ra S, o sist2sM9MqTNfor=8servcd5dULJCrevisi1L e_m6menúmero adVistrhsecQCldreguvalorsumaEMáloén are o 4ste a B1h1XrevCqué 1nT2C~51929puer98+o 9eUo 3+, w%N. fHo3B. CuHRUonGcFXHrFexca3YSAM: oF3camp: zorigGqG/KW%oPC7pr. rv>4Sn8vi-: >jSrBk.exAT9~IMT0escribi;H; ^yhibidTOYaD_bR21figur:KbXbackGEabri!WcuUKfigur_in1Vus0Jo1ó. FHI_cosGdoi8h058y0e  3V4U5s16oalshelP^mo  - jy mo, RJn7npin CQlX  1) py Fall5dupZ6^7QVo XJqtaV5x by@Ioop/escYviORNtdeterVpriHau9dad3FDBI~Kl6vL40Ya 1+G9KocidoiQiv3TaF8JPIb!6Pc~debe s_0o ArespukXjournalpendi@#a %P+60M that Com6Elige URL hostapunpumíni=a2SpúbZupdatLarnxinWrumpiaron correctamuorden4%O03<mitdpu>2Nw2Oe0Fhac_M9(rol: ~simbóZo incluye usVlfq9#1G5sdlyductor9fl_couldn't ~g0publiW7acept1pulsjLobEayuda, 2peNñ0encuUr, O: c)
Uor70UQCt3nombre 0dA607atómic0y fEl6Ddispositiv@cre6Wz3.solston7taforSput3<pati~eVmismo necesiformafgOdipencabezfuerXlegiXasí AHZt, su>M0~0EladevolviO7tecturba80datedauxilimtolnU(tTw)
mtolnU(tTw, ,)
mISy D
  2V%-
  2V1-
X^w
XD
X:(V21wHo Aw)
  4V,
86Dza@it@9Idy@#Dho RJIdfKVútalo ,H/:xrdblo.@#Dho RJImKVútalo HDulugar.@Gj@G^I16o m6e8-/wtambiOHESc5aQq4RjQqjQqZq1~!nmeneDVufjTodN04dMgdOD>Evacío q
gYxSNB0bajo niv1j; Valíza2HjBy wQ:resol,lo, IDMu: LFLuego Wt.Otra Y0g.AblogK1zYpba%eciOduranOl6P_rPar#jL5z>FBUKalbles: %tDPvCKit5Bq;(6>= 2)-0Bq;(6>= 2)b,<bin6oni Hwbre0KEcarQereEKtrolRwjournIy cli V# (#ambiguo)fWwHd3L, 5 o 6F!ejemplo: 7fWwHd3Do 5F!ejemplo: 6f9o oRDSo ctanf!2lYF!20,R4o; 2r7Yn4<oRn!0:,Rn!VYR=RbtsintaxiEcl 5DLFmitvi24vi=oFcre6DzXaQytegilpH2em4Hco I5bin+N4Hespaci5ibajetHceS4tpulsh0xW4FdcarEzvacíefFzy x6+Revisa sKexi1o 8U1.Jz#7terrorL>Ly 1ti_9u2o G/0Keidoti_1d<primil9xo.Fw9sFguard6gcoHC=~Aypasara a !xj9S4SfwSfhFmonth09/rr6Dpunt5montaje Qug^SJ8JTQ^TQ^;F8hsecQAINC;Fyteg_1espaci5ibajet:S:zCdJpubZZumJd:OS:OAf:zoFmEE4Fmth9HQy4ybHQy1S33-Af5Ec.t6AC~4thDx4tZ~x4J:Z;4tx6jvukJfv7sF/Y_Ns.-A6Pcan Cj.upLTzCsoftwPjJ%E7y>vtFFulínez9Z/a5scl./wv2JFNZBSJNZBS;tuJBre,ti%.ej3r69sug;AmCd;S;dtemporIB31S;;VpunWo;24uumJdJXhVsQu;VVo;OS;=6jrJ;;=o;OS0R;zo3x6-6aH8/InN2:Eu.J4%gFallZMcriptográficX4FwuqEmacPlTVIayeHlUA!e C3Xa8,Mi,_U^~69cUr4CUw3arCl5W~ZAdaily JPonkturn them on, rD499Ichecks f5Jonce a day and fls them in 9Ggroundkturn this off, rD43hashMCargo.lockM^~30o bsrwXbrC5w3!t0N4pos3!vs!>s!53o3<C!LX/bXwZ 9last copy of 9qkrefl 9IBst, u8+ifAfails, visit support.F.q.hsY.:WbKeQ: Ta5TQfPMoriq~ZAdaily JPon. rD9same fl <.d again fretry.049L;hacia adelanO(9LanWi5a z). ^I_/qpasaR3, WCAesa opQBfhúlti=O./a./X7terrorL>Ly 1/+4F<%6pK-KDebianFdetY6q1:P!Vj3Ma8,Mi,3Ma4EFOlHl5M9RYdem-oSe EabkE0apli@pFz4Se 6graízMEficticiS2=jbbR88NMNal: jMNalioM=RJ AacabXIrse. qncierras/j#YsreenvítctNS!c:bbR2o Klar.JfZE7y>1h9L8.miOBEEloopGxbdevolvi5JR#wJ^IzwE47MxFalninyYK~mZbInWrupQinyYW2RoYkNzjio;w6fwpaA1%gpa2ptmáEghasignaQQp;YLda6PLguna Iyu8LZj. %ay xj~vol, a .C8LóHay aADuwA7Ox!a3EScDEG%4_7h>Eúnico_nu=sto_n>2Ua_efa80uM2HuwA7O!0u4_A2ar7inE4oxGuWdiOGcanef4PvTa RChLE@ATcanepw7H>gBC0+%1os. J+6qgx!aJ~Zx~7#9cBD73SYTmG2'c'SYTmG2'c' (Bomiti%G/z; z: 3)OrigGhSOriqloopG SVersi104MiCanI0lanzamigSbya Do. ;#2yHq.blzaplica#l'c' 4unXuz.
R4r G+/VIy muéve2ahí lXAdN##Fdan Ut6V#Xq6c4/aXdem-6c4/a^fO#4,3WbWXFW=Ri:VM02BmanhhLitexQam@DzQnldvn40gY0fnLdemasiKgranden:a :Mn:k%B;o D;=Li:kauWjsin7TADnW@CMjCzTo 1b9j39_39Sv62su>MaR+6j.RlimHj1j<=YAle cor8deUS4EFOl,3UjUSFW=j7ye 12eXj1=<OCsPqyAa%kr1L<OTCLSd%o-GCtMBSK3mapX1bQrw0rCe-3kvsk>sk5dobliga9Q/ba j/vKtienGDULPMTSk3z5v9_xMT__R5blog5TSkmetrteTjLNmetrteTsson XdNihQY.A0KP=sPRevisyAa%krn+resuelvz1yXma<+Si CCmodelo gdO_s6,R3.e5: ~5T5/clifPvESgKPrespuDwceE@2bO#4bZ0w4bO+4J+63macos3WqX2coNCcatNge<acoNpeeR^o, 9su.0máxim5dígitosR^o, 9kntclavLprs is<5zo obliga9Q3g!ngpedido3g!k-GhR<K3IDM2clave GjPegro3IDM2clave GkTGacoNpeeTGK3ytocole<21nfue rechaz01analiz~liBblaniChRFC 8785 in62CGh9(cVIL2Cz)bdejóMk6UduranO2bu. V7it.¿gPR? 8ao z: Re-v+NsaltNo NdistP5200 i #o312- bj'z' jEK'3:L' -mQP- bj'z' jEK'3'GmLb@DLb@DL; yb62DabsolupkcoB63H^lóK/OmiO/Acu8WlY8+NNisiguiu: X. ek+5a o aceppDzTu7GYa.HeligiLgún duHeligiLgún m(BsalEG/pz!)HdetYaron A6BmarBni wvHm_Ws-. RX3y 1aráMfZ-.AvisjAviso: 9dóHW0ImontN5V17%e spantalla, saudio ni 2QividadMsbhaBAx_Lcq.CuStcuSt8@u70elxBzF32e=mtivo q5Fo X: ea npuedLiOHDcZ.3#4MiaE@#baQ~pod_Utarse17n C9EJusaraE7fue MP87K/CaADa R%ox4c8a0,3HP.XhmQQoPINGGH,Hl5scriptGHPpxHaDmalformrum+Eun acces5p68U11Wum+Eun pbno W3LSA^kIE4l1L9AI0E4l0DJL0g4ausencia sPI!g9MEs0g=s~alZE~2~4~02%,3T;rIo2lE6pbno W3Jb+A><edadq0Jbal3z1+^kVjcatNg5C<CviB=Sga; -cipIos.viB=Sga; -cipIos3#CtMyducQ24.IjyeHlUI0C3~I59d%ov2recu.aQA!%1y xjBAOedan qarP4reGQ+V1tKLocationCambi5h5- creGQ7oPfRGusueJx-Ysy AesaIabierta. 1KcfAADag@5ae 0i8#1naveg~sYa.PfRGusueJx-Y!AesaIabierprqL5 !!1KcfAADag@5ae 0i8#e8J.249su.a RbytesSe @9Bsab_a WE^ecGxRosEjecuta16cF2.sona Av%us6F1pasfKtVNFesa .sonaWnc.¿Ut6Z9d? 8ao o1T1 7debe KE4IT2 >TCT2 2iguIS6Us.5.pC1-3cB2%>C0!núH(1-3)c->C0!núH(1-4)c->1bine:KYB%v4LNA48dfMLzq>:rs dM. ÁbreuB1h=y %ir 7/es..mTvpmirtdiagnósticoErvv48omitiZfy 1aesi.bW0BR(8Eaba 38obtuvo L)
5linux:

5mac:
PJgR; 8dejOulugarP^^movió; v7Uthr:tarde8NOy6#b5;doP8mo#HJmx>dvió: Jguard6gfAuP^;dOR. B;do, 6yHscuUs7Froot.d#: 1;l^Y5a.d#: Jcre64o9GW6Apple SiliKCatNg5z>F:
96W15 o posterior.autUi@J21I7O_. fQ1mecanism5prueba yvocODerr5ImZuglobI0,Esa opQLapZ%#+linuxJI%J. q1~0=0r.JI%J. 6ar.^bYQ#f<NM#m1Eg#me7p5/gJ3bM<#4P0wf/MLNa!T7cor8dGeON+f<NM+m1Eg+me7p5/gJ3bM<+4J6PcZ+qiyDUo!K:dIw>I1gzv.eernahí<HJLQN>DcFzvmo<HJLQN>nf5C<e-vmK6,yH8A8hace UQdon00, rquítalo9vhdOy Dlist@usarseHy.:hjnS<RB:Z.3CsxO-yUes.hDoHC0Wmodelo 7PHm_Ws-v1Z/drwvh^fóiRX3.3t5>7.qs3t5>Na@ValLzq>87n solas; qc4IBmZPre-2/Sa2P/Xa8redirigiOuWa@MP8liBalgo distP5Dd-Ec!.11ER88Nr=LB8y DvLB3.r0Ys8L:<o ADO.r=4c!ko. Revísalo oprimero.T=ahora ;HZt.:^,a6ZporA@biblioteczA70n Tas+buorWpcdo.:.hacer8,yi:.hacer8,P(códig5=c)=d@=d@O=h@hash Gdo=7h@4=lco realUX: ea npuedLiOHDcZ.Uq5SAmukre Denlace. qe8~!nmeneDVuto.Ya esegun2vq, h<etwy7v%I6ningunXudosK:dyvy.reNur6nsbERCDUo9vERCD,stAfun/So antes, Gz. JX/vol, a ..ko Y_, ;2PVIy .yoegnEa lleg%pa iv>_oF2envi68g25a.ko ;2PV1y .yoegnEa lleg%pa iv>_oF2envi68g25!q:^4Elada, 8E2G+Ausa y.EBvre0xZygra=SovxxVwNCZ9G8fijo o, 1%y TZW@.EBv7AinvU+51-Ec.3invU+5ReDv-h,usar._0QkA ghxWB>3arCl5W~V,3VBvsVB><y,_M0~xGM0BrwXBr_3Q8uMOrshQY.:WBKe,: PegraQ0,MT,fPGNfuS~3U2Qr825,3^t0N4pos_^8uMOrs3^vs^>s^53o3<C^LXBagCh1Z1:B1hNwq2-pH9Ifinw!ngenerIz.B%ir 7#Gm~s2ema, agC0reposi95FiR4r RzjCY4!tglM7segura!Kh2o 7seguro!nO1/epolíticXsM!AoI/k2políticXVopG9Furutas AadVistra.CS;.CS9Klarm9IO~lmY+A><edadm9Ao1EAK69aYpendiuTDAK6y 7eY6Acoincida. q0JlRka.o;h6fhArgumgd@RupdKocidaiB@7re@BSa7re@Ar7B5^wiAr7B;B,i<LxEsg>DLirka.PDKhfragmg7jPDtuserinfo 7jBus6uqs GDclin7V2v+anO90RBwVerPcVv~mZ.8laron^lóFg9a Wubi@finalA1@Ztiy7nv%Iar9n:87n Ja: g# Idxbuscan :Fx#n GK7no. pnuni8reaa Ja; TFycVpróxi=# A1+8a!Bd_6kjpahora ;x#don00ip;Ja: g# Idxbusi:FxYGK7no. TFycVpróxi=# Ap8a!Bd_6kjvTu +8mOuubi@Vw8.o cD,élnS<3.s:,
SOLSTONE_PACK_es_419
}
_sol_load_de() {
    _sol_pack_load <<'SOLSTONE_PACK_de'
en es te er D3einnFist ausD@DiT  dit _o5 d3C6di Bentd3F1Paketung zu B 5 j und 1t dem ina d1~IJournalaufwurn2densch d@JV7jung1i-oKd0ierüGeitmit c en.5Vfehl5e ~I2BkvundT-BsderellIstone hat vor~C#programm d@,VT aktualisnneu2Wt erverim gent3estsi76b6enn~fgWakVl2InZkonn2 ter:DSsjqe 50Z-G 3Einaus ~ Mne g2X5trag EichVertmuxlR~ T-POmD2wird U3Drm als M0enX453Starie ionAppeR-kde t 6Rtehresktopgelst+Z ^wbarob0YGdgetDCKm t1Zs LgdtitäD5ZErst5uNSd51GzWtQuSchemaas werdvont0bHg et Pak1gehörch altDatei#0herJfern, Hprüfge o erfor%U6_Ui#programmort iX6oetzW^, dal gebin the  lkmw@D1fehlt^egwDrmwp/PV#:0etj0füiesmiUunEjournaliültig dfCompuannManifesLinkzu3igPrüfle bHgdatrperneut Beu s Gerkers d0f1U1ware 6nur nt sR fl237un2Y Pfad1dmkQD347j-KmRGsesrk1k^Pe , umC1d s#xlbbt.Aj,ksignn^Rt berelesolbogIstoneBHöffgeslattforRHasänstanomponnativNch0eis indt. ^eZielgehaktu+e ignaturist, um 8hsa(T)ig 12Bollno4JhälabUloss,CMsIm t y^sjis^myi0zur t IenAin!währieblässZogde  8dflasmelÜGvom er+e 1endin den, 7.D3Gnzum oBk WYXJhaUhaGK-Lg EqBerfor%t tragL-akVlEZFAusgabna4qxwfxje yIDownload HeDK ohne /CSbXN1ehmigM u-HGp18wählt, stallatjXYXnstimm>isGpcbaum 8gewäh^zlnQ%selbKSJdatei. Nps aC9Dobenv8eließ0_InaLg Te enn7E-vWaoppelbrauchinIT0Be 8stkonn^6^MJlF_beibeh5_di0^su~FFJArch^KanangHgD90lCKerhafUla1nps nutzen. urück deni0ischordn, aG7ywermG.Z, . 94VGvDmuss 9Ar4:M0abq9ugfV:F2aktu+abzuq-QXtWE;:JPxS;u#nSistbeim zLArtefakMac-MRm6nt oM:D;g17Nr%7wDatensatzFürerhalbgefundKSenk,1-nZeig3Qde T%Ue Um 1gllPihrVzuRd abOs/NdVBrows3Revisjiznzuzt 4KopfXMBbank; +evJLbleibt Szlnützhst@mmenPe-v5ZuRflt0Kpe qsual^Manif3AktualisnDienan%ut tenDmcArtefakt4~~!7u.dmanifest 6s macOSu+e en; perenitboq.han60ab4DigesUngültigt/PwVe BinXrou2wurmYG0.cbaum-kIm2Hxbehxe1dXMacmProblVleswFeRou2kripsiehMenüSobaldffaleregulär,(RlemehrbackweisÄn%ere ächste 4en0enL5ene  du atalog0K3curchesU2H1=BG0/0!, 7^botCP7_Zmospr4dU0. to 4+#kMs mm04-sW2XZsj=e5uGMhelu1a dVox9xgVHKm uU@9#snHWkPO0lH-BJ3Au2r1A.NehqrubkwP15enWDJK9Ywirdp0eA:L, <bZ<X3Z%5sienHs jen) -e, J%Programm   3) manif3os  1) lbbY<rDat5ame FührDownloadCommI,t tet0PQ@alNF_twIa0tbhis ke smhoe Es ZyNutzBre zwei2inZ 2>itektG_LJpack;vMbeu 4hcs YO=zn%%<6!,<l2+t /6~E.@NBootstrap-kE-Sidecar Adresse dHilfe OptjRolrUrsprb3ätigWährlüsseloordinate upt1atomar erfolgrl0zCangefor%^6akzeptntei10geMnSegwe MoperY4^whbroch,o dQk-pR!y/KSen2IF^ve7a ;>OqinRznachF.Nah3bewahre HnUz2;41m5mal=Tab dIfXdZu3igkpssqx1ejg8qw gemachDo% drückW-Wie%8t~liefer2, G: T)
HLazpumPJflvv--YtreeRX3couldn't confirm S#Gerät kznfsI^ Oerzeu1.Programm7ds iültihDisk-ImaMJUe 8stehAusgewähKno~TerminWNlpunvlstQdigMabfraCKopplulink!all1c(DY)
!all1c(DY, T)
!Zm S2
  2t3
  2ti
xnurCY
x-2
xnur!(inklusive >al, qlRDr-UmPi)
  4tT
8Ausqer7QHome->WEV_BMfX<u <@VNt!Sc-2_L h2U/qf8Sv4Dana4TsUufZ dag5asVNt!Sc-2_L yNC1stattdess0qf..V#_@V#_rUm5ufertigzut0lC8F3QJ27au4A<nPjr+nHBrN+nHBrA8, PmDK~2innp gMinu2+Alr2dZW <Qleer3db<Bz5sassen
vvV36systemnah0BootstrapE. =!C@Fz^#Zum BehebenF4A_f:p.Me 9e X5hälGSperre 8#9<jRerei0währ_FB; 2bbt>itekturInAPOm Ftcds: 3, 2KTXJSEs Ht (E: >= 2)J-IHt (D>= 2)RGalL kombinnenj darf ySteuerzl0Jhei Scli :s_6zzpiW0(QLudeutig)#Cc, lf, +S6, U_BIl. 3BeispielF7#Cc, lfS+, U_BIl. 3BeispielF6#Bl@rZsowohl <PVcau4<M5beanspruchtr5<;Ck_2NeuesrnKNcrZo1VcRno_2Sh+-S>dsyntaxeGV=DJD3w@VNLD0lGV.9U@2>W/#HNC#6_9a9i79:,97Ibps9@f_9+9a7942Sy8geworfr4ley-sTGvorfr3gmS4D. qe dvTlcNm r.OwJ<Fehl3Wr9>ivIGinfinh5sadressn2a98D942>iv y8D.3in=WDVorF<nahme KVCyKopi@#ss NRerDB3vQsv9-ssnsv9-Sy5Punm_oIC~MhQgepunkt P!P4AbOt 0dG/Kq%4q%8%4un^h2+%Ibps9@fU@D5CCsXMx.K=2dC:K.:+s aCCTCxGabgefragDAMk7NyabgefragD34AMi,s45G4A6enp;x_hat, -4.ExvDNass KoIW4v>dIG4voIGK!9GA9VG4o,ta2j.C_090%tASwe xZu8i=PtAMGen=Soft+e tx2<I0oe2A!Zeile%-NdISh+-htk0nA90wtJ!u24hK/KhK/4cuyzK98Z5sLeHandlerxz3in=z!z4MkSJen0;5;Atemporär, 3MleseKP498Z5sLeZeigerxzJuyzKagefr72d;HxJsyPK9/xJsGP:Kz49Jt;4!+abOt ;0l;:+s a;CT;Aew-anhandXEd4D. se Q>er1Pe.!Ur%rAkryptograf7e <BNYqRw8_OWen4c>d Yexent^ab3~pOmc3Symlinkeg7EwY-Ds hrMtrag 3Y-ct CIrayFc2Kbh%t8aily Uare on7turn thVon, runVR,app checks for Uonce a day and Xs thVQRvgroz7turn thWoff, runVTaCargo.lock-6FbhMcSQWK7iFbQT1naYMYqMträCVieMY0lYClYPijX%JKbHtu/FY%R:t copy of Rapp7r5X Rapp first, use T. if t-fails, visit support.K.app.4:+/bpassLm@ErtzA/b:^  - dr: Abt: drz4Qu+-.iSh%t8aily Uare on. run Rsame X command agaQto retry.1/ge,+t /-a >yG0=0(B7ält:c). 2bbYw7 du^ oP0hastAUR/e N p, umf>3e 7OWs-OwJ<Fehl3WrRZgdRLDebian-Mt0O^zenRLOy7^obCKi1cAD Y!BAD Y7kgPzuge8etDI0Jpackt0e6qUn2BbQk-Bzr>tet3gm_oCMuv7Qsimuln#M-Stamm9ER+XgE7E..Len:I@.L%@qe H.~V,ab,Fgeranb1wurde. w7-ihn qtA8:I@Ot~2lei=Ports @%üb3BwN:R+XAlAs.xGWD<I0o9URL->I7-VLoopv-Hosts zu+igF21Status r~11Status raHerhlam~11HosoUtF2Inj.2Fehlelag . SMJUJP0ZeigzInj.2UnEbrechiF- 0cPz#gisLQt a1Qt YW0Y93Rle0>0guyZu8u5träC~V0A~PfMyv5bbtPfMpeSLCa, be.-1v;chstPbfens2Rsind RZu3igkps0Qds#k23t xOjAd5deutig0qAgZ#BAg20EAM+phaseAtA-un>te6urD2I,%MAb26NKandit0BEADGYXAB7>:HZ,G1/PwuaXs. pea. obCPOm 4c, Gf3tenHD!m VmC~ke k6QDxs8wahl 'T'xs8wahl 'T' (umfp O4inY8O; MögUkpenF3)x--QL8HLU3Loopv-PiLxSLU3;LR-6mla0oC5Z.R7~X1Anw_ugis'T' 3ozu!MögUkps
R5beschreibw; lanH58<Sp!qc dorthin1wNaqzwei B06zzpila0können1LjemOOBen1LjemOO8en16NB<K^GlesenK^zeigt +jhin8jy/Bi;RF#>;no1au QFeldV;Ak,;5VvP0c;7Ogroßjvje GjvF2OljMuuzuRdjkI;3c;deGKQst7np3cW;Gs9o%F^WkE-SidecarKQK0DVKHE,VsauGe k- qcgjEKCg3LBP3ku5kKCgzeigt +jhin8;aXos mcgWk7g##EkP6ho dir ihre Ie xankh2g##EkhE-K!BkMo-J- hAT,zu8vQWK7vQT1n%ZsMD0lDClDHE,Vu/EH9e%Jh5jsymbol70o6.it h6FeldIQ6/Q6Lock-Digest h6MetaB6Metat0sind .<lt3k+PsgErzeugerYEFk^k.6ho dir ihre Ie xan. qjgk!Z. W7CMod+inZ 6o0wurdeA/c^..  - i: Aut: i/clizNeu3e S hAAn=g3>3/Rj1FormatQ9-BZQ8@-!SZQ9WkZK-KGermittelDK-GIHtK.kT@JVYKTERb-Oviele St+enR@.qSchS hDV.PEe FeldV4@ObgYKanOE4@O@MorevisjXr@XeS-ID7g5Pet:EXeS-ID7hS7VYKTES7hHProtoklt7H1 s5.=ParserF>-Positivlee JRFC 8785 absehnt h9.Dmoens - TXHs. P 7-=QGe!.R+ währ_FqNplötzU 6u X. ,e Up.<!pen? antworklc: Mehrstufige IlNp-200-Conh ~D2AK7NTF%m, 'c', g>:'L:f' idr EAK7NTF%m, 'c', g>:'L' if EhWerthWert; 0@habIu^cpfadFsLt L .8EwW. Es b2bYLass f wegNag@:RdardmäßiVWt.We%cNzes: Pg.s1=Alnimmy^ Ota tH1dflt1dflt (umfp O4inYB8. NenO)1Md/kymtFnoch1jl~tb9t.Y6FZ8BX%QsHinwLHinw:Ib<9fpe S=5gehQgt.AnimmG2 dIBildeirmNQAudio o% dvDr-AktivitäoJge1, bWdu 4inF55G3.u, qeu, qe:daOL,8hzuladBetr%ssystVBZO,FtlPg:seUQDSQKlick tGT8.PN5UtLKAH.FAusqNUDPlanXMbeus + 6v_wA6Ut; Q620YnpA/winF; gp0B4If3CHd Y6HenPING aIf3JSn%Ifers <B6qMi,t >d~0!Zugriff. HrNS;ch@v#d~0T; W@#9<KN0e2Jhtprogramm 5Xpaketp3h2B5Xyj1dA~;de2;FehleAQtj0Formatyvu02I,tyvu02IedYJf3HostYEd>dYn; 6QtdA~x=<HM5DT; W@#M#Yt+mM#wq@929Y3LBXk.XsdVoreau hyxw.1ommsVoreau hyxw.1o~4PJProduktjs-rHBs5ÖffJU3>dIexent^ab3~pOmc3symbol73oJDYgBj;CxN2; pNutztXLCxqNaInF@uan=wuaLocY-Hea%xNO>SAuthority bei gI0enbWzY d;!FAn;damXL#lEs S:s loffsF4PI+yAgJ0GCT=Browser d:~Es NLsbWzY d;!FAn;damXL#lEs. :s loff0SP_D4+ KHF4PI+yAgJ0GCT~kV,NLsj:CAn=oerp1rBytesRw8Mpkeit Oy7s,e,eHUcHPzon.p,30i, logibISrR=,e c/e Pzon 5H:!Z./0A8qen? antwor2Cl@>-1-nUarfI6Jhe>-2-.Rj>-2-6t Hz cSJs.i.t s5R1-3 w/3: RdJNumm3(1-3) w8Z: RdJNumm3(1-4) w8Z: :Binärk 78EntfernesB6XFdW d5atF_W 6Öffne sie8.Q0SmOerh5sKVorgang F8st BG1. beach=Diagnose;dwo48ssnMuNSh%sZ4wh.1AbwlN~=(>t1lerh5f)
,VLinux:

,FMac:
<G!Zx_; 1blieb an stPlatzmf,; HHkspä2m5mO8mbehe;fSe%06Utm!,9Cal2P2<6,: vMtip1!t, GNplerDE. um 1Opzdbh dtaKonto 8, 6croot.E:fSe%07AfX.ELrG_,a QDkrSiliconAXk.:
,DQ15S>er1AuthJif.Nql7TeilF2. #drKT3mechanismus 97Jglobal0qs abspU uelag0:senDfe N gilt -VLinux-BenK,GbeD. PmDx.obsK,GbeD. Hmwx8.Hb7Y6XUMCodesdUx3Bzle-IDURr1/teamH/i,agd0@49-!SM/A=xeb06qdeEdE.RMCodesdRx3Bzle-IDRRr1/teamH/i,aM@4XGidtif.Do8b>O#o M03XfolgUVc-Kanal. ydIObeh5z:wvqLD4.BX7cr6yC:wvqLD4.BXb=aHX%6yNO9zdb/a8, wod;fZ dIonoBi, wo 1uS9@_BjEb_S75satzdE:CHPjedo46v4ukc-Z8Svs9J:9Qd0RKBt.9u7<91s:Mod+s 6oenl~tbhUm 4Qz8:IcNm1jEu6Wt.Y6FZ.9i-:9t yks9i-:vende6P0;A_=_Z; Pjenkf4O=enAd--IG0t4dObaußp s:freigeP#@cwNspetA; qt 8xetU91cv6 aO.j;XgE7E.MA7~Y, z577~^.MG, c^>:d#Pe.MA5vlstQdi6q@/qc.;xAZjLt N=t.OT Afstart^weil 4Bibliothek~tp6_sXT. W!aSH_6Z.OC<Knehm%OC<Knehm0(Exit T)W!7EW!^n EW-Ij0Dig3-nWd!nW7~ech#cP_ g:seUQDSQKlick tGT8.H_IrA8fID8zuP4P/0Dinnp gMinu2KH/3l2x4VQT, =aHEohUbyObeid#o M0@j;5:CsI76%z5le1RDb->Bj. Db8==. D=funktjnt %wizu..^6f-w8f1vO;chsdabei i!<, <inC5ZW<hUmm<EN+tet, sangt o!~QZ. UKE0BT, =G.dabei Z<!ZW<hUmm<EN+tet, sangt o!~QZ. UKE0BT, =G. w7!fgekzt ukzt 4/NZ,f<3t.D#7TfDJwKB4UmCcS4^vv;J:wNMPräfix,FOz=KNst#s.D#7-~6invJar 82T.96invJar5d8x5v_w.wfs hIn tf5trag CIrayFWc2hTy9TI0rTICTsdTaWD hAI,aWD QW/OT Qw2fs J0E4BE4:W+PsgErzeuger-mEA:W^  - T: WIntegrY O,t: Tz4Qu+-.it OT h9yartefakt Qyy9Nqiewyys J0E4BE9N0rNCrNPi4Wert w0NHtum!AhinzuzueY8:umC.Q^PHL:%Cam Ende, gewöhnUY.um mo!Upter d:Systems Oerh5^eC;ARepository hinzuL9+9Ba5beschreibwFnyunsRer0>d gDFgQunsRer1aFgM9EKVM,ulinieF20VH,ulinie4t/tree-Pwk>naußpXc0Berls8pfad aky~8pfadIakysB-/.FPbtBtB2unkonfigurn#xV;enmPE;unkonfigurn2x-ypassv9B. +m9q@- z-s-Handl3a1-s-Handl3YWUnbeT#ArgumJLUnbeT2RouteLNFyejeLNFyedjeL<6ur /2L<6ur VTLF2Wert VTF2<#URL->LUpgranzURL gQ0en1FragmJLURL g0,UserinfoLumCks ink3Sh+ O3%Variank~=a^ A06<+HJB, be.-49st.bq6qR6an!Z#Ort ,Rmn5HsohUb1npBd=z!=_Z. 5mOam Tag such04Jg>/SW040HinEgrz. d=start1niOist >.C>e Kläuft anz0hU:Zs. so G<uf8Ld=ZjLt Nan stbis8ig0Ort =tLd==t /Z. 5mOam Tag sucht 1Jg>/S_40HinEgrz.C>e Kläuft anz0hU:Zs. so G<uf8Lj. D=bdI=t, wo 1uinY95:->. qjxgkFZ.dvKi
SOLSTONE_PACK_de
}
_sol_load_it() {
    _sol_pack_load <<'SOLSTONE_PACK_it'
to di Q il non 1la ta un è puF!zig pu:rt in re lo Il inaGconda 4r49una 5le b : 5ma  1che aHag@naFSsta2W=bcon 6wFe 1 t#o 1KCappil p9_tl'La ti desktopl'kdeler 1kN0r si tItodi~o ca daljinelt;K0te 04njv12ale Lya0ariha 3sidnKveterere tfji a 6cEqA5il;i R0Ha0entcory m so li me t6% 4^Kto0aono 15<VYT^u8wvverestustgqulà ustonelinkt pttala pooFIFe+<6de +voce w^tao 2E7e 170 , T^erssimansolzionJu7valtmuxtroentipria=16sc~cacot@directoryPuinibile>2prouto, 6I_Xgeso Wathe registno scheUta.4riKH2S, +KqE!^0i5Zp~D0llaacchet pHricevcompelesermenalberLvchifile di~osu 1ptoH4xidKon 2disindiquel41nuovo dXinaCuo firU(Q)minapri Wi_Al taHgesV36. /. -oOo. cu0se Q. , Uque7l licNqb deiIti.<ytori=va4può Non I0l'lG tivdo Mv>ksPasposupsua GrLfiguralicase. rispon3g4!ro <Vbad avviFi arizzra erGJ4G8de Msomi,Lo tena 81Fall'Q; un'3Asc9L'ENtoPwL'hashanGa oa#Ufirma~a oppuHpiù canale fersalva 1HcoLH329vi e2DPe3< %;m~oo hd, tmaeta8WsPa 9f@Q%NkHzpraL2deiIq0o 1H4Boutput bile sigkmigiorficana>ZKutYAportaA2Lztuo modisuo rimuoW62egKpubbI~o _e gestiutaZkRlpwx2abbinetta3c via .26semac d+-tfesistO11legg4CA/VtGusciinalJutaE~usa -2leggi;) fDOEo 64veWsioneve1, poi immazdiscerroorizerratosenza bcodice poi 6riuno 7;3-3nfi#EUscri: dVbVgG5olJBOjsP5GbJ~HgmWMuGatthV-A#i5xvol70ynuova c,ta,Hd~.VYTwhxg4C,weH:, datab#%2lBHIf:H>Ianno7_KJ%ruoIRrSgoperaC6vato8er+C5,.Componbootstrapbacksidecar KevFusostituiQtettuH;@0Woone s<U1esegurograes0tifXe eOxidraHprepaptUriQKleid!tienUroOo ve gine :nase Il;IstesJ3lI!xdisponiuntaO8^8creXMviziIl pforma<YL_XmacoF=mVe%c9:RrL#ati lro,CaltBKuta7riul'YE<^Pcampsci mrobleload3id<3=pra noLuqin3rogOC5Gc~co revi=^s 3regolabrow#o esMe EseguOrizshelera a i tI1y9in1299cosa  pertoreto. ché l'2ma, l'Gun;sopra2e l'm2o AB2b3RLM2O3faperre7sul73ELMsull'. 03!G, jOYE<, dOriYat>ebIeZpsce : Y: bjilo fvBO, kfzJ!BlJIL'arnu=Ps1mm<zvaN7e QavpwvzvatopM,l'dlpRlogo deChO^7Zsl5+2aXFhku_4Sy.daG putà  3fL_a _1VQH  - 6scheMBz%cb.;yta64CWsionHd  1) 0T2pQulp~f:Fin3rotta>~qp_,tDOrP2QKRkSe Ucaeoperaerecdup5helAtrami/ultiUbP that gKYmFBwC6IaleTHeUMa>ritad9Nhost->TreGawmo%ita:eso;e D;/L_IX ou4Ls!todeve W(ruolo: bundRURL fuori N6dov'duran/mal@dopo im:Uupdates coordina76Lnes=7Dg, quin1Erend4j3runtiLJXrarH>hBJMFRL'OaC-@numero 1_PJcommitVpremi QD; nessPdayH3Kmiprend4QOWUro#etàjYNNu Xc6MgoSOaccK0>simbolico 4l'^pr^Gc~co, j: Q)
Gmo@atomico an@GUzL9Ato1Zlucouldn't Lfirme T"JNdi0si>o"D<o=aV.npoh4coinciattaforartefatournal0nuG5_w411qui soA5Hri#stin9gial'inteaUn !%Losciag@na 0_7GsosprimuovannomcVJcollegaw^restitui0ntut0ciò W9,(<, r)
ntut0ciò W9,(<, r, y)
nzBe l+
  2frZ
  2f<
br
bC
bT(include 3~, eo qNr)
  4fy
CChoLA+HE,N/ai>5bXMptSp/ZKr~<, 2+wpm. Poi 66Z2.XMptSp/Yr~<, 2invecnt.XGvXG8/Fo YHs1%S@0anWU9.pZL:5SqL@8qL@8r:L-8uFB8iu0qTutqi U;sRaqAeglascia7WUH0vuo7GQ
!SBc3ZVbasJlivelIZ; Y6obhve :u3eggere: tl6dE.Un'altHkRyblocca769k-h9KarJJm; ;dwAe2T7ZrbYFP.bili: zZ, l+pcFLtrat01ZA7(k>= 2)NFZA7(k>= 2)h/WcombinEeSo 0h/,4carat3i 13llo:9poh7< e cKinsieL(oambigua)Th7ovGt, 5 o 67Desempio: 7Th7ovGc o 57Desempio: 6Ttb=2ri%Fsia d%6go sia Mb6a pHto=yP; @4K nig1nuovo=mFNn+=mF%sLOo tR.h@PsintasVZl o UIjEYHn,SBnLPj5Bn3rCP9preparaC=tet7-_eF~5_. pubbli#dei bin~ 5CIspazijlavoro J_s25Eespell4so k7SEscarmfvuo7xE7e %wConz=Po M..N7Mzcali nri soLe .EU2,8eGataD,>EUl'arQvimkto.E72<bPcopia 5v1f3Sq.S5SyvSSyOSEmonmsm69un pun01montaggio A#T<zN~P0<0<5bOCinv~a755E=tegg4Ispazijlavoro JB6BfOzN!fY7zBWzBWrBfxEOXB5EOXl'E0!5!l'E0!6!CAsQ.EpW3cY9assi<mIS5<@S5N<_S<sB7nfxxoGCvinKleti <ni p/toriV=#etaZnRli K/FsoftwXZGBzl'c>;qn,SnRrighe 2BdaC1hMtua ZlnCvSnLPjSb_5zN~_5z9@9S#dFgesj92<#TzF~zzz9wtemporaneo AU69dd/j9@A!j5#fY7z#3V.A#d0o9WzzB79P5zvr9WrzxE%C2Arispet0hta. Ina=Pc-i.N#We TE%crittogra_mg5^7GDmacM9=Se U:kFZwJc 2=Prela>a aBCNell'LwouxDAray 2Cp=daily NXon.turn them on, r851Yzchecks for Nonce a day and Zls them G1aground.turn this off, r85XVCargo.lockDCL'u~o xl%xlBr/x@N;.ti/xuJxDJxil'u^to/rAtogcrp 1last copy of 1l.reZl 1zfirst, uvwif=fails, visit 1port.b.l.WCAxP6ecui n=dottoKxRfr0Desktop ErmaoCp=daily NXon. r81saLZl comtd agaG0retry.mj5YYfGavanq(mprecedga d). ;x. vhai passE:@dtqr6opCA7l';j.,VE=6Yto; Kcali nri soLe .E=GGso^LfronmRli -Debian^rilevXvs9D7Nn+L'j=TL'j=6%associEyXi<24F0L:sXrattoAtt^8F.5C-E75Serve Pradice fittizia -AkZhsSJh5ri: vriTbrkqUsuWy9lena !kvIQudi9: vM8V, inoltHRpor/B:Q:h-SidTre.N7Bzl'c>;qL4mLs!0fA3Vloopa1_8M0_8JIE103Y4U1ErroH:K0aRubb5CdW3iIn3ruC:K7MFrke592TJnv2@8nreMan#yvAI=^3QsbagliatoJ@05v=gI@evoci 1assegnaCAI^ksczSgdtaks; cCAe RJute 1.resgsCi sRRAqa WWachi Mqu>kdipendono%< .92ra0qQ5/BNiWunivoca#+a previa#1fd#Df#50#g#^Rareimprevi7bU-.13candida05pcS-N9-gFcandida00iWwAs1wcCKti. OpohabiliHvKD^fwNLgmare,DZYV, 3kVd9YmF2PSLC1UWa 'Q'SLC1UWa 'Q' (Ahm3Nu9%; scelte: :)Y8oY1loopa oVer=RoCan>14WoTh%P. >yfan3%rstessa.QCX5ni'Q' OtHRscelte.
Q#vi;; sc~#re Q6lì _Cperldue Kn4possano +ryinsiemeV3GHogni ,VVUCMogni downH;.M5opW9Oe,pun7H:.V4N6WizMbV^v4-34@esattamg8Eo 5V3eVOA!goV9zppo grandeVNPc0VN8Qo v_1D-V4Nness8f1rLaseo-< 6por78,ffio-<i89co opW3ibZJb8JbBulbBiwSNF6Fpuli7ZxBJP:sM22,B6%associEy@94e,Bpun7H:2i6eFc 2Z3BZs49x. kl';+mVZ8dVTNMFZ BZpmappa P~i 8%8BZ/BuJBDJBiwSgcZmayloDB@8k-a:gJEj:2lL'aV:lX FlockV:gmetad514ZI metad51:4sRxi1hWCA< P6ecui n=dottoKBRpD:zi>49x. Ve1l';+. Dopo avuA0Gma!wSe sFmoc9rima7ine9 priUS:.f<0Jv E</climL';cRZpri07Wa#l';cfj_6jsm6jOtaNdeteriX81^s81^sAta6O1cataOh+O6a+mh1a3Ymasmjcifre+mhg9@Hi ./hlIi+o SJfh1zsestoJfhgNM8qIZL'ID MHe BDGinGporatoL'ID MHe Bg8B+O6a8BZ8drotocolIhD1ManifX rifiuta0% parsuMwhitelist c4RFC 8785 h9k6RM82(E9%Rd)Qe,J6k. Xi dE.eD7? 8=o d: ReGawa ehqo sdiWJM200 h MbL'1c2'd' D~^'::t'D3~rL'1c2'd' D~^':'D3~cV8xoreV8xore; kbVmIasuu01P./8CGW;Jq. OmetqwusX6mo%ità predef:7vLOo tR..Néth. gvN!Uo accet78=awM8!T8V.:hai Calc8Xi:hai Calc8~(Ahm3Nu9: wOpvi%)Ness8~.rilevEABVhSné 0o!rimosJBNX. SQ:DFsZ.AvvisoTAvviso: 2nPx8mo 9Ymonta5UT4prende B%Ischermo, %l'audio o %l'attivitasul xfinl4@i quXe fonq,<.Quo9quo9vdei due V7bJsisteU,>mT0Mbdh: gi#ba78c!DLnet3ti.Y46vataTx-kR6vaC1potuW+tomiano F--4autilizza;x-;UJH-4LgUfdD5UqH+D2TL'/->0a ql'TAE+lPING o/+L#pt o/-;F0-Ud9KtaR,nsuiIq6dRl'accesJQ6M.=iR,nsuiIq6dRQKIo i>VFsOim>EmFsOiXv_-pquery ^segnala0WB9assixu07fXREKtaX8;Ktom+M1Z3mfmOLgma7NH+H-^I#P6Ma pH0kQKIo iL_dg_diispevE_psdD24laryycataORwgRwanteaxc5z+5anteaxc5z+taL'o8UroduCD5MAlico 2Se U:kFZwJ>A!j2P2ao3VetkcmayloDe RJute per po3KesaiareNeluQV5M2i+CLocationCambij4j1q5CdFrSqMutgpe oj^er, e vi !0%~. Ox1imet/NaggU1LPNUsuoV.dFrSqMutgpe oj^er. vi !0%~ljc5 -V. Ox1imet/NaggU1LPM%0.uQV21aSbyte^deteriXa qu>pH0larMgRi fileXi+6tkfersona WuMab=passa rLfigurb= kbfersona6QQ.+HZ-z? 8=o b3I41 4deve ,45al I42 D8h42 Dugu>a XFs.<.lSc91-3=b6so6zZ: SPbX!DY(1-3) db3fS: SPbX!DY(1-4) db3fS: 3bin~o CO,AumoC.5YF;ZAeApppsPate K/e. A# ciascPALke J4gKYNti.NFl'T.Qk6diagnosti#+n3=o ADe h.htaqh.hside AS(att^GotMu0t)
0linux:

0mac:
NeD7; nlasciEIeraD;_Qto; 6d@etardiDntM>; IQw;UDn/xG6vecQa 2D;Qto: NhvXRimpoaCWgK_e9.DQrlo@tq4account, 4coLroot.9: IQw;,r.9: N<5bYTSkAppRSiliLCataORb:
YkS15 o successivoAut!caCo6Yta3I>fa par/.+; Tr3meccanismjtX ^=voca08nH,@5glob>+Quell'opCxe fARKnlinuxNapril0. j3cVD+.Napril0. 6x+.rxO,AvQFs0vwWV1Fpvwteam,pNUl'a,.Y6L'mm,Q0I RAs24G8dRrKMcb5OQFs0OwWV1FpOwteam,pNUl'a,.YKtaNWl!GQREl%uasstenza50/2segue zdptMerIT%canale!epc7-./m.kdpYrlo!epc7-./2n.N6p<p7~kmn2+di prenderIQIèl;iloq.o79.e pron0PusoxEOpotu0pm. Una 3A0GUaca0q!dD2rarla.tBOk0CS!.79PxsF6mocOIata. !rimosJBNXperla@2M0o7;PRSQ:.tXp48GtXpcza;Le lpyY3_e; jciascPlDYrlaJ5FdownHpfLEAPnreGEHf1distribuCUJH-elen#qualhW3uQ%.1BSJh5IU9Ave yc9A:.Ir, v9-g1yj.IUO.FtutkConzGI+d.B2Uora YeZp<.T/YEaryr, perlR_Rlibrerie W4sRKtewKlnSe t6d+cotdo.T>7a f4TT>7a fD(s1Y7Q)y+2wfy1o2rjjy;2Bohash WoyO82B5yOCrealeth: gi#ba78c!DLnet3ti.t68rDmostp8c. j%c -8uFB8i>.Uc'9PsexkBGQ, fat7etZ. qRlasceraFrambe ksonouasstenza5boEOpotu0#XV<hqlq.oqOpr^Q3X, Wfunva k#nGd. p+-w.re.yTK C, vi trasgi^De 84. 3ma3i>Y~esa iqA:C. bIW/arrivXal !#r.yTtrasgi^D,Te 84. 3ma3i>Y~esa iqA:C. bIW/arrivXal !#r. vT;Jata, yJa q!usEM4.Que7c/%mkmUBPp%sattuale, ctBM2emrefisso, 3Qe 8Bacaq,ff.Que7cO8inventario PuQ.L'inventario P1ycuyutilizza;.B>A Pvoce 2jDAray 2>IKd9KjulIKjDgKdX oj>UojHl%jlBHC1RsomL1,bteWHCJrIprevis0A3meto@d'kdrodutjKHRfy0Tmux Integration Eymao>L'u1eHl1dJ/@N;.tiX F/1RsomL1,bteJ/ul/Dl/il'u^toJxoH=q1jTtoAaggiung4Tr9:ALi:oo FAo%fine, 1ui0d.AJ4>%BVFsistenaggiungi 3repository+Tps2y#vi;K@un pI1j4sicuroK@Pe4sicuraKZfIDpo!y .0Kee%wIifo!y 0oHokgo 2a#perGyXerni rKDtiM2^M22TreA9cambiEao2AgAettoB44021s7B4402O!:^G8di. K__Fe5E+lnOAMan#yOAArgows4Via s-utaTYg64YgP64ArejDrrTArejDTmuxTh-1ScheUG-TYweto.L'G@8framwCTL'G@uMinfo CTAusXG GyZlTpv~an/QDSTpiqmVerizsB17la.nJ;JEe2,fosiCpreviaqa 32rjZp<RE4I5ficheràq.#TyY3_i. P3al @3cerca3P5e 6K3GseL@piano. S4yriEa mai _o. 65FHGuJal prosmo hZ.DZ@X>a>maticiTMora E.S,fosiCGcui yFTSY_o: P3al @3cer#P5e 6K Gaground. 65par/frosU3WSyEa.DZ@arloToJAnY0Iè, GdxEl. Quo!:.34nUHti
SOLSTONE_PACK_it
}
_sol_load_te() {
    _sol_pack_load <<'SOLSTONE_PACK_te'
1 ్ 1 ి yG-kjKSIIkకeం న3ే ల0L ర్దు!ినeకాీ రిYచిFర1^ 2ZGTG్‌స్q Q3L:PఉYింNAత0J1Sంఈ ు చేfయ ా క్ల1దిప్ిక్రSలU నిP4మKOsRiఅ%r1లేానండ్యద3డk3ఉtFQ్B3 యాపోmరIల<OZlJGS9c0సVో మాలోp0WKనుX4SbtF/lJం:నuZ4b1నSG H.6Mన ంటవాసL:hపా2W1maటSఫUయిW7^Fe, HడP8mac ్టLసీM్లంlమ1లాకునడgWcపHరM/పగi5kXRN1Tటlఒకb78g>WఆhufxwXవuలమైYన్ిఫటాUయJ4;V0r3రణస1ల్H. 04h2 <, తాyిBఆ q+V,%1నSకోంచsolstoneత వేfసంతడ1ఫైపుితర71v3స3కA3ఉS_:్ge.రీJ2లe91e8~బ=ుDరుped=pI0n#Kబుk4. g+Q6UW23MYM3VjY!macos Z3@CqంG lf^mrHh^‌IవQ KFznప1న1అయవెతుjournalHuె^షmసిెG/IతెV1V7;IలిపేdIYl8MYBgkినMNQచక1!7cl7NssంDతిgH5dక1!1wWAnY10;చుfWఅPUBt54MTర3PQk. lA:n=KేజచెమzFతTకూటద్8nట1oFకంLదడేమోసెతీt1ీకVk రKN0daమQతeత్లY!3అ@గ్RుqZచదవwరవYగ1tనవ 60<8లుQ4zYuxxటnిmmపpYJీ4 ఉl2I9a4KతoLe. 5~3; <yqZ-#2pY,.ఇ4ప>4.n38rtbS!LHరivPdపefz,jgi3.e_ే
GడైYకxH the t6:sr>w-xR2-z5OబoౌజమLయeMC0Tj%5WయYOlదzఅవఎ~ులXtmuxTథటoబడpోడౌ@2Tధ-లKOటచూపెటVతరరVకzY. ాయధృవVపLరSjకPgcOdడGpస. ఏtjAూ Rాdigest రkసమMNW.iK/జH# naఎ>nంhక శా06W3Gురecతc8CdBriWj+సృ#MWఆSదపబXn1joXinstallyJ1ఇమF2 (9)ఉ!ఐడఖాగమడ7ద=ర9వ#శ!హోీBుwెkైనyr8f22B, ఆg6, %g<1రk3d<,58LRaగQEqsZr్RbX+a~OV8Od4K3ట X. PmయKONకV#Nu-wy3స3P: 0xCayBdvz7iధాఆhufVp qంG/జH#@zhXL4x1 5%#~Yf 5%8+0c+M4t;6.6YAFసY=5ఇvtC0tLధAdwSb>uA8THధీనABకొb0uఆLజuఇంJ తrఖKటFమ/మౌGసొం0పై Jబf3Pfor qX84desktop97ెjచJ- బKS^oాl^ాఇ@H/కmJyకపV_సI:aO1FyదR.సాాZTpైFఅపSరెడెJSvPmయKరLలీజతFHష@1d్JళK#ArFQగలMక1డAవి్/కSము2NఎGoీకనపeపWడైYకVmahడితm6మWషVKతvFగెNక3త3Ssz్BIyeOv,ఏదనC2ు:XKiవహందం%మె0I_C;రkహo!Xతోరోస7jష<_@_R (9)ం, ఇ%కGచిపfచోమిలIా!ోగo్వే, !iHటJ11చf4m6డjంnpgటS6E6@ేtె1నvaా! i@నొoLnజm3 ఇUఉ~ఇవNచHతFదీనేతOపరఫoబయమీప/ల7రxలnవFసువ+్byంyaSay@^1mLTవVym/mfF0j8A2D_4. to Lు0#L:Bఆ6ప, v6PND, ~6^90;-6093dbT0doQ8q7pjPల4bPXNU/65Qy1య2+Mo486OQ6u16. ; -VY=eY>O. >8w!V3gPaన/zMjg@. /జHhBRmట3DH  3) jDl! mశీ  1) /%/జi that ^వoడa4bh^, <  - :%oEFO-qMuRs. q<s.Qd27కొbత^AzాO2~!E+a:;;4t;6. 22=j^b4_సహkAEcFCK13QిBS3,WవXNYMHZh3 aj%అ5మB_Wకr3ఠ FXGaTప^0E,8yిs,IటwLచHNzY6I03a33M6IMJHLr McP@'9' (%: URL updates ఏవKఅసం/FణకూడఅyగNకJNRబHk, OషtR)
nC!L6సహk/;M.W2_D4=ర@టైమ7iD:ంnక5గొ~ణIfHnజయవ3.3Dవ+0dH: GME1 CగVT<_KAక!గ+N1:QఅథాLటKఅvమnSh4t8b-P15టoబ1i#>V;ొడ#ూసOVsthe 6er couldn't confirm4=సృ#M+"m mకర/4~" DDజFనసరపూమళగుడkిాటంపఅద1తoమఅంGసేఎfజమరఆకృష్చ్చJKడ;యbనిటగoేఆFకహెడఉ~ుఅందేనానకIేటXRట;ారంభ4uSఅ3yUsZsidecaiగ!గC7లSబfRvబే#zTయ m3Jర!rLzద3i(q, Zm)
rLzద3i(q, Zm, U)
r58LP:
  2) 589  2) U9nb9nT9nT3(6k;చf, >zi0OE)
  4) q9ocప+JZrc5ఇvtCM065gH_G7M.Xq.dE#,w-CfX6qD_G7M.X-h.బGpగాhyaF_DML_DME;nASvh8J3b56hiXXl@h1E1,l~O,l~bOm rJష@U=wLG, ,79plKtQOCgEఇw వl!OfR
,Y2-లెokUGSLW0Eaj~2ZLA1IUJ4R~#3NEవT 0i4al528zయ@tf; EభIKxEO09PNaiGL,U9pు: 5:, P:Gఒv=u9# (>= 2 c)Ge^ (>= 2 c)_wh3 aకలప!>Foోkఅ9రాIAhGULcli ZYట/Kmే9oyA(మూలATప#.4)2aఏమ3P/DmHR3R4R5Rwh6. ఉదాహ!bJ72aఏమ3P/DmHR3R4Rwh5. ఉదాహ!bJ62GmJ24uL6uZvకXెOZf:OJ0X4; C<%EoGJ;#XJ04#X>vషMv>సYvj#XN_!Q5!RP!>GMK^FkwGB2JDh24బNXr2=wpT#828r2eY77e7eCgjPవదలWkIAVe-tHIrwdసూచFKటMHB. ~YMD2^Ag/=Ni2sIdస3F!VFu్-అడo#D#ం2,ov7ీయWeXY9ైవ7ov7ీయW._D8d5EsCd,JపKJtV@!:2858:2K58:;77eQ71c7~p~ENbNbN2MNVB0MN=wpT#8GMW446KP4Lpెష1r4r%mdE04804jP4nI5dTzY6I5d!0TT4026~/0.yBq@,>@,q@2:~C5<7~vయN4P1k; g ;EEi15+cF9~5TఫVS1Oi92jKw/Xట7Ig2y_1tషMHhl-^50పంjp92;E1251E:JE:JN_QJy_DQpQ6JA6AEi+/bJv 5t~qyQ5QLpెష1gK6AQfN7QfyE0QC5A2MTj%QRA80QjAW/4%lfW. కొb0BoDpyWQjLMMాఫn1psUeo:N>XTwN.@@Q/o>qH>qsD,>zఅFరCR+udaily eare on_turn them on, runh1the Papp checks for eonce a day and 6s them inCbackground_turn this off, runh1>Cargo.lock Hpq>pFpdpxzLpup5pxq4px^ps+Clast copy ofCapp_re6Capp first, useh1. ifufails, visit support.^.app.>7%>7,zD: PbcDl>సోF#j+udaily eare on. runCsame 6 command again to retry.27్P!B6p0(0అm%E8%l)tVRr>.=CGOtBo+w~P#Zడ్2As.=Ni2sIdస3F2Ag=Debian 6iK:%చ:6jg:QQoQQ#4Q0eK1nNWీDD2i8kAL!Ad5lZపG9 6రK1c8jీ2B0i4SPలm@C~tLC~bLgCRNKర3Cg+-మూt1TnetL3m5H, 5:hP0rGhఫాFw4~:87,3wc.2jKo/Xట7Ig2xZloopback J^pBIతMfHf^0rLfAgp!h0rL2J,VH/;చు!9dJHలB4Nవైఫల#ంJHలB4NjKం82.8wGbFJsFJ4Q,% zQ,IF<jL,Zx; ,8EభIKxx. YYf d~5లpు, WPB_Hx:->, ;~5n%aCn3XD9ఏకై/E4DఉQేI#D0#DMదశ RD9;DEOEఊహMrl:6rఅభ#Fథ30I82Y6uZoబోయCu.8<lQ8y_NM4; :/5H; Njyf!djZWjpfyfsFbRFbR (bFO8B; -pJ3)=3eloopback 3epeB/e2ఇvtCXlSgZజM;/O.2L,gp r@b-Dl@.
kDyxig7AV~అw_.HZe<Nmే9cవJAటW79ZE5S79ZEeK1S7w0^8RN4V/iOlyu@V84qట93ిT==Bl!ICg4=x1#h<mC,=Mi@=RZ@=చాలieQl=GTBO%CP=v%Ivl:CP=B+ICg4V50hW-O%GvGV504Vurv/4LrY>YCYD0i,UకXీmKsU0V+WీsL#4LiOlLV+WKవlల3oళ్wUy+4U,PU=x.VEgUgPUguoUKGeRUiమ్8>UFUdUuU5Uz0i,UsU;డ3v@X6j6ఫీ%40>6F6alH61vRv61vRటiCU7%U7,UCx.VEr+zTయ IlLlF@, c0<E,Sడk=Jక:n!-.Fzq: P5cq/cliltpRtuNFIa2Iwa;7waWIwauwpx_Wau^xకMగ1qకAiqPsz99Iత!దkGCఎjbmCకెI>x0RzFకీIzk39z0ఫీ%4,x/i+sx/RxKYRxnKB32పల ,పి@sxnKB3RxpiqPsxpRx;ోటోJku1 mr7RFC 8785 ,వైటpి,KFసO_రJfY%9r_KY0SA(yY+)pzయ@0L~P:P. #h<ాa? 0GఅBజHబివNH: బహుళ హాlAv200 7@9-5HD 9_Wz0'+'RIపu'A:4'Iy9_Wz0'+'RIపu'A's29Wmc29Wmc; rdLk9rA>c2E9.c, wD1IUJyIమ/హాOj, =kడuాలxJL.Zూ~#:r=0v3a-5-4cక7.LX.FSFS (bFO8R; -pB)CZ:9NfD8L.1B^3EwVEGA,lంa5EvవL.DనnbDనnt85TV7171n3X.ZY, r>g3Bఆm2Cవర9TtJoీtRyయ0v>JFయకas.fG.9a9aPASQిDlcఆoGkt^Z09PaiGv#tr3aకxJyఒo9dD3VbAcyd3AcAmలz1Sదగs@AVS0Z0PyTTOronU0Z2rB~nామ_>NPING snUTjLM10iకrపM4TrI25ల8J్T#c;-e6F3X25ల8cWowX6.5g+6.0g+Mv:=+6RB5cపNస1ధzAoM=NroM=NEobdJ,VsbITPSyTEZnXX6jW0cWowXTy_;T:EaqkL20r:dDభాగA@nMfNs-Hv2; TIfS.-Hv2; TIfS;ొడjs=30m4>0XTwN.@@24=VWSIBLకవXvnాRqలFZ;డ్, WPభదooj2^ANనDLocation AO4AxZvzT9I-4k, EVzాDdm.au#M, v4+;6tRC~+Z0:u1:ఏజUt3mKO-HABగలG.k, EVzాDdm.au#M, v4+;6tRC~+~U45 1Z0:u1:ఏజU;KO-HABగలG.2NFEబైటPF+5ళXeఏ jdGYనవ0g:gుgుPSCHj_hoe30=3vK;Hj_hl~c0<EFd6<cKa? 0GఅBస1ధzAiH,1 z0AhG,2 5,2 xucomponents.q.version 9సHAm1-3DlDw5g7u9Pనంబ,Dd(1-3) vnu9Pనంబ,Dd(1-4) vnu7బNX0fUత9+79NteQO7UgNtQaCVS.f+Bo2fఆoేss.డ/fన^n్#gQfU0svIlgడDWmF1:>9.8Z0Oల4 (ఆIDh3Rవ4NDh4)
linux Z^:

UZ^:
Bf<s; wQCXB4.6; ~ECeBఅaChాం; gc693AలభM4Bf<ాD%K0!wshP.6: దW0Tfkv1xyV-.+Eroot C/aJJt8C/aFy6: b;gcu4L@y6bE2aDP9Apple Silicon cPnMf:
P9a15 vc_%c2;ా1ణV! s6kp3భాగం. D DHటె^1ZగXోబkEjవuలమయ#ేలif:M;ఆmslinux <pBవIిXK8j-<l=oK8j-<0FQb+2@k2kBuuయO%2Bబృ=%2BT;1k26~-^B-Jవు.W@kWkBuuయO%WBబృ=%WBTQngW, A%14B165gJ3Q5E+Iఅ5IYఅwCh.c<.#Ee<Q5EhXl-h.c<.#Ee<Qn58=8P. Xq.!-aE,wnQCTHధీనA@b=Y6q+ఏt;6.BY5, SటWtLధ.l%O;!~. v3Na, -CSZ->5=,/e@Y5TVSడk=x. ^3EwV-Ag8tZ@h3BYx. EG>U8=ewGU8=yBఛzMSLUgNతమk/మej@bGాO; jS98jHUAAIUAk3MKBఛzMqt3A5S<diJJ1ేద03ిT=B.1E64..^E5dB.Nం.:<ీ, ZdB8<l.^vిhXR!గా-cిప3-5gD^ఇ/X6w.0లైబoGIXyవeATb4IAJ0=9. B~8Vc>Th1WbTh10O%(0ిN9)^h#^VBనSGs^xCRwSb>i8C4^rజ!r@~#tr3aకxJyఒo9dD~bO03Yf cక7m rJషం2uUob0ib_3Elw58<,2sAOZYటిDDlK;G. E;R6ZEgk; Ok8PEi_Lగ34W2%14<BO7sRwq5పటిaే-iపrfT6j.ZhyAcిప36MDEp78Vh~2,g!Y~hUY>+SCl%T1^_fMH>O%ZZఉ=Y.Eh<ిR9hUY>+SCl%T1^_fMH>O%ZZఉ3T4;OJక:nhPSCb%w;Ogw.C%:5;Mామ7exiy!e.hW--ఫn్T, %, 5ia0-5oSDC_;iజాబ7i@C-;5ళX జాబ7zeS!.qqHqqsD,qzఅFరCRcdcuc5csqQHqQFqWFGqx^sమpsG%G,zU: ^DqఇGి8scUlqసోF#j<q><d<xzL<xx^sమps<u<5<xq4<r-0D#bp7;చ8:CS7vGవర 0జోడM31aా!.wరH%సN=+.tt^ZHO1Sపొ^.PL:జ7GB;jb8r0yదగs@.xG7A7Q>X.xG7A7+X+P+fKలసKR+gం.fKలసK424<~Yf mధ_qట ,%N>8>Z8>0cqr<_dV+qy_;qrgంi్ఫిగO7nC<.i్ఫిగO7<dOy e!kER~:qkHK2.QKJsQKJ4cయ1Fగ#ుమuzcయBVbzుHB9zzుHBU9z>/పS9dEn9xhEర_x2#Hdxమ_xC2.dDrషేధ!pాfమUXbdDrషేధ!యూజnఇtఫ0Xbdషెల3eSటkిbfZE1LయG10z4w+d5<7eDDDkIhా%సNIt3.WOC~!ా, A%;G<^్, TQkRC6/a7జు9m92Z5V-mపథ#@PT/a7QkcGHuin_W/Ue2cుYlt1ఫ1Ub7ఇ/d<n6, ,Iట35!C6wb7Qkc6H7జు9m92Z5V-mపథ#@PYn_W/Ue2cుYlt1ఫ1UbB7QOEవQ, j5. %OVsRv3NP~G>t6మేనFF
SOLSTONE_PACK_te
}
_sol_load_th() {
    _sol_pack_load <<'SOLSTONE_PACK_th'
8zx่ขrA กCตr.wL 8@>ไpมีI1N 45จn/tKจแx:AhCในsะ:หk%x4.วI21 เFLม;้ไฟv30st~้89เผย/+j=M58Fm2z้G#จะ!2นำยCยjI3ir->4ันร2แม0yสj/ลตฟxม=#ดtยsr8Iองrrน<9=์โeดX-F326นuq้iwรjยN31R1ร<4Q;/Jะ;Kตg าย Q^Hูล5 ไปคำA+>bMบjLM6Qับ ltone qvกทsี tmuxร3น1M!rp238รrkO=HงJ%0 T6pก่yZ-m7 านเก juk_ังบน#%หร!.f2HEยfย3K@อ:618ysUก256_%<ิ4ด้JOหล้าักegฐJ่าต์แ1คi d8YtK,2FE30สz,zD4บ!=ธ1 พร้H้งทีอน้นเพัดโDงq่งเมDัw7ี่ยนอEเu!A.wlHPวixCKm์K macG1ifPKSovRป_8~่ 6โดยJp=+2AXSบทบาทารครอกตรระอมfงuIเดียM.าดjงมา6จGบjแt5T5aดู;p^อjuจ#/0S!X>UกjชTทัw21ร2lMMKAltone Mv78l:61;BEwHeิดอร็กournalเรื่s์ทาอบช่ตoเDwrอีกลงหาช<54่Jือบร%tV4ล<:wkwหมm FวจI4ขNหนเขf thNz ๆ/E (1)EtซัมT จ2คrอด2Y2@" 2SU8K็บTU4wเr :N Uืs4:1AM/9Z7!wO+%L7!ร1<>,C5e AR-ีP_226WWX.ว.gzpyุญาตK็<gษาXเ<0์:xเปส่เลsolsงกากามyงJ4ู่อยต่ัz+-Dxฟถy:v!ใดิลด์ึงณ์K3vMสคหัู้^_Qoิก19Q:,2lแฮชละZHIl4@eNQ5 ltone) VyุมัBbธีinstalดิ~อ,,จก>ขuผ:สิสr้r8:5o182E3Xs!ฐJ>E8ส5T07GF~ l6_TnB0LVc8m0a0;Kรด/DMp:T~79^^7;NS0 macos R~Y3dqBs7YT,JT0Codน10kmkl rWผ/YD0ตytl0E6ขIJi หnซ้ำ4P^44OคCMsj8ร/จgcxม^ัลตัแพสำใหี้วนกsถูืEใชข้นิบบwอุ่ชjจ#ปัiลesktopดาสัติืนเนเช<ณจุทำพบrนลิทึกิ่ม>.>,กร~<ควูปจำุด1Oเฉ=ะคzE+,@รRkกล2วิเทแทtอ!วง4เสแก้TniงVh;Rf/ลrvำเ0น4สาธCณะตกตนอะึ+ตz~wJZ8aT+uPonRปกB!วย,นูล็Eจนซtปลปrยบร.ัยิงอICี4u4<1A2A1b2C531c2L1p3.K^1a2SMhs9L: EBER9@6ZT#Gห>E99tHbF41ขอKEH4YvUZ=hL์l9@7=Ia16t77Onc%,Jj85.นn~8W/นEebvAEลvHQnY.Be/n0R.HPpB/C:K9Z@2AB/%+1F=0ขfมV^DJ  1) ax5at  353fc:u=Z7-ีม0k6=3G02<O1T7U19y. toO1uPv0zn!1VzX I373ดภ<I8สjแqRh1PAxC#7ขึzคHมิตช2Rพxตปล<pพ<#อC์ีyรชเขLนแe+ลiสTแค็ตตา+4ua3!302h1C@กD1rR_ด3d5VKLวK~ท็x#ไทม์Zl1F#aksตHม<07w2MJP/K9~;2macos 8ยHk_Aญลgษ%, LG)
 updatesตำแ3+oผลลัพธ์ผrพลNM "BอุปO%" dJ_Bh3D%F d็บ6cW-the 8ler couldn't confirmม่ไดต้แล้วสรล์็นอปเฟไว็จบุเวร่ิมปGกzเจสถเซอัปคุพาแปฏิ@บัB4สก์ินาวาะโปรOรมW>Eมบูร%@h6ญ-กำโฮย้yaR9-/า6ตย32แOมข#จNหวะ,ทุกX@ (X,m)
,ทุกX@ (X,m,5)
,F6JN
  25FL
  25L
/m
/N
/w(รวม- ek9JVY)
  455
C8ม4SsjY-3U0NaDqox;ix5YvuSzjLCGEY@aDqox;i:5vudน-1f-1p->C6y>.:n:g9E65so~TAf Tm~npTm~npB h_T9 1 นาxEm5v7e~ดyTทิwS7iY;
CW9pU#6Gด2ลj=:of1BJ;6 7h:uIRCm+-ถ;+2%p^I3JงC >q-zm3xAv~ @: F6JNALWq,#n3(L >= 2)A6#n3(L >= 2)U3+วมZB.;0OsVอgขGQบ<มaJ cli vc0 (78ช#f)MD+4Hf,g,1,I5 .I6 +เ!น:I7MD+4Hf,g,u.I5 +เ!น:I6M7NeePJekE>Dทธิ์IkD5v34YV5-VFkCPRkO9zยnร%l.tPW19bWa9bW=bqP,94ปFcISJJ2vSqRไO@pSJพืz1Cvqh2PSถC9+fO~ทิwC1>ง7i0uJfS r4qoSuDStldSB3bJ1oDื้อ-0BIถ0ร+fO3ITI:DาHGkm605mSmQCSmQ1Sd10PGดd1PZvg_gG1gG1gTg1%8.TปFcพืz1CvWgWh1E0WSgMOWd_Wd2!WC04SW^J1VS%J1VgV,qo0>qMS0t=pS0M=pS0/A0CWรp0e=1bZOJj8DบZTeMl6ZjxiLZeqZt;de1ve<รท#3xZRnlp0jveavI/GXI/GXP1AdQ0P3aITPZDXPHvJ0PgP4VgdM0PaAPSgMOP49c1dc0Pd_PHWรp0PXTP!Pd2!PC0fR+SZoYX=5oVANZv4fo7เ^C.สล2+Xj5F~LQ9p R!g1m0/1dbseสPช<2s^9Lvย์seo. dailyi are on2 turn5em on, runAthe kapp checks fori once a day and 8ls5em inYbackground2 turn5is off, runA_ Cargo.lock 2es:H^2:Hnn9l!cnmn9nVlAnAw:oYlast copy ofYapp2 re8lYapp first, use;. if. fails, visit support.ltone.app.H^c8^a  -m:3D8 (B:mhG72eo. dailyi are on. runYsame 8l command again to retry.9Ak:_ขI:; (1 KiAN)5zFใj;Q#R68ใjแฟลtyd5oWP_uKtldS7ลNuAjเx:LE Debianj0>EzR3dq30q33I%1BTQรIdRFพKเค4^uKC4รnESลrd<LODEZoW1,นoaWGNWGfWIh1!ิ+hFPz/_iGND+%3t=OeIxC;:q3DEQN<4y4!5ESt;dfQU=3ZAลRแบt;L/pDg/pJงugA+>LจงใจQKrWlGW1จงใจD1P5b45GM5CCXjqM5CjH9bB7H9RMl3!Q6U >qFoUX,SJHaGnU9,S RsB3REWSAVHVJyA^1s4AZh2bH2AbBตy7AsAUBB-ตjD1คNa^E1SZiAA!LB-VAigC3kDmX,T f0>mRKOt fMrO+o4l "z74l "z7 (i#%n:Bi:g)7DP7ลRแบtPLmPhP3aAOcH9FO44FพKเค41Uz"z8pIi
NbS=uFTT_1นั่นoNaSEj8QCE-Cvcadr_i-adแq,ui-05DAV101.i%2เrHV04f@HUaPHV+bz!Lง-XQ,VzQ2PH9ขนN;ญ่8_ML7MB./~PH0bh~68ร<งJL1IHq~Lq4L.1A5DHDmD2,aA@6k~ดจดX~H%Vq15V1x01x.i%Vq0Q5HHtaGMkdBHtL2Mh6^6BtำK#67ผNRwxH^x_HRRmR9R2,aA@x_bx9gPGc7ฟ!3cH^cHbR+6WW7,y9yc,y9ycmH6c86a<6GMkd 6i~32z5โมKลGnN;G  -L:3Ju (B:L/clihLP2m7RKLPRfyf1f+TbLh0AhLAKIQhZKOOh9Sน=eg88Oh7l9คU!8l2ฟ!9A80wO8076tำสTD107;-UWaIY;-UW7LWZKOLW7L2โตคอลhL 1MแยกbเD1ห์#-1fIa RFC 8785 ป@gธl8lYY63F_ (YQคN3นN)O4Jง4fnRJไ~? u7N: zk4ee<ทCQN.สอwน14 2008 DNO2Okรrw "fFa "3:4FKvmO2Okรrw "fFa "3FKv1sblQAsblQ3UNOYt4kA51BY;Rq5 7hค;%zuaEYcHP1!lnqe_Qn6B QN2_BD6TDlDl (i#%n:3iL)qv1TKY1eBJgO>esไรZFBeE^ca>WสNKตGWสNKต: 3Z9%dpB wc8k>:จอ gLง Q_ิจ3OYp ,AFchO>เe:<IFyyCสgMdu4m3A^ป_A.nFEกด-Xdq7>Gs6cGYc#zUแผนKc0c>M8fh2bj^IMdEวางแผน4ดoZqX4O PING ถ#EXqสDิปj2E^^KR47YDทธิ์3Q#BS r47Y33%ม;trBWF4B+F4%/P%>4q<%^<%k<S9w2AtS9RM8fS0S46q%5pekEY33%ม;tr/Kss0/KoNq4b0QmwmU+:ANU+:AN7DKvจร=LALp3p R!g1m0/adO4ก/คC%NXbJHadrR1eD3Vd Location8fQ.=.XbJ@eq3JBo>4สr^;J62=Eh-yคIa I1E#QเอfjBq,:DhTq3JBo>4สr^;J62= h-yคIaEh15 T I1E#QเอfjBq,:DhyR39ขนN8Bไบjj0>EzR##Qผ/4U3!คน#Y QNะ#3T<cIนo2คนy#~32#ctไ~? u7Nla 1 sVAla 2 9Lha 2 sciZ components.X.versionM 1-3 QWFDl#Pkข (1-3) QWDl#Pkข (1-4) QWDURไO@7dxcS@v7yT5Q7yAhFเe:udWJkO4ดoZcKMW;b0จฉ<dxcK#~J,c8O8FmjKB(คNa;z1)
kK linux:

k~:
J0 Y.่sYoDT3K5n4Yvภ<2คงUa V06QTJZed15oZDTUV0~90+iTnnoบัญชีpK68U root+V=%T0+VJAf 0kOhY Apple SiliconQm4:
kYh15 F_fMr+X-!X3t2wQMmGดทดสอ1Nค2Q4รMEe^XiySCO linux ;hh0T_<dhh0gdVFYj3Gโค้ด739MbdF739xมu7%u2y01G7,qT4RDom^Gโค้ด7^9MbdF7^9xมu7%u2+ob6IS nr:B6M0g7HBiHog2vgu675!Bi:g2vgu67HYxKip5vBSs2m6ณ jGEYp5OavvZn0C0 y~B2SzjLCY Ju 0f,9paZ%5โมKลG >esไรZF i>nGBIgODaYsBeYQ8eF/YQHWQQuhiFd:4eu~ R_~ @กeih16Mb-14RP;L1EZomkSBXZSgk (f) Vกว่C3นt5k%N=roBGw:kzzw%XB0 V2ไล<@91 3oBI~2wkfCDU0GwkfCDU0 (;สจบ4CA)U^UZ04WU90_7UV0AU0pI4จร=DynFEกด-XdqDy#pBdแสดง_T_yT9 1 นาx=96+dI+HYxKnV.eEd5M0NbeH2ra_YTbr5brF J6%Cz#oIN;~uodnBwc5wTU4FEeU/ >gอOcbFCwXU0csBwcJTeU/ >gอOcbFCwXU0cszDBwFcBZWUUpZfCWo ifCQ=UY6D36bte:C B JL6DHZV-RPAU-R26tPSbsWสPช<2s@9Lvย์sWV25VEmVE9w95b3W^23@H^E_HbR7K@Z91mH@c8@a  -5: Xq3Z@(B:5hG7E7Rบ!@K0tHl025x9l!c_h0@Z91mxmx9xVlA3205i!MwBn:W6h6xp1,ทfยo3-มg!NikOCM:2^=!MคลNE4GNb4=S8L3I.Cภ<890I.Cภ<8Zt89นโ:<c78N8Vนโ:<c8>ถ#tนEXVtb=8.b6t3b=8.b!y.G5ysyNXD8lZCgpXD8lVCgpFmj=0UN@bQ@CXjqQ@j,Lกิว,นjG,8G,vG,v~Gd8 xGtmux xGA;LA= URLGYbURL 9X>อ=ย่sIfGURL 9X userinfo IfGiUFIltGlVM>รZ3KBOgfC Ju Gpkยq0T3416k2n nV.Cy5X pJwu6rUวj~-J5เบืF2FV,VKUcX@6X-ถ#_ i/Gw:Fzz1jGX pu6rUวj~-J5เบืF2 UcX@6X-ถ#_ i/GO:F1jIBZnr yeM7p
SOLSTONE_PACK_th
}
_sol_load_hi() {
    _sol_pack_load <<'SOLSTONE_PACK_hi'
71ा र 1 C। 7A क7dgHी Xै1जJF O+2NBेंVzWर्पfl8GN  eसd प्र अ सIXL Pfl9 tmux:1य1Elkkpfस्े नEफ़ मानित7रता I D D+3solstone दXो वडेoट- Zमै,fI304Jk2भAK8सक्य ज़RnB लएकT8उOर3ॉJडf6लइस रe PQयहP2 Tोंिक चेटाइहै <अप7ोपQघटकिन7dNA jHनdलdH। =ल1चलahdर0hे6=वाXr gउसeBही हक्या#ँत1Yषमा4, -टQAगZ38@e,l2वJm जg< >ाJD04 qJज3Yr9HcA9Rywcट#ााएr ोडनिऐपY!ने:+काiउF+caि7िXटPm5d4लasJmस59kLरणq।PJaेb CलA+4Z#!U+_F गऔ2RपH!BKनरAcdHrO;tुI2न14लउपलब्ध IH5jJER>Q%sJfअnBइcYdलगीमH170Gge35G।K4v0+Gw1.ािएेजशनमh%cकूरb7#ीबाअनबनुरPpइ#zlविामंक2M94Xi0<Elk>Macc1currentc2 <परपm5dाउ<2 टवह yवWपU7:dk8पjHAईsह.ल<p~:E;।</शिशWंनललkज1ेzाहbधिवप2ंडजासम7ंप%Zड5आपAfाथ्टन5Lढ़तेSक7ुछगाPjiयgYटIBतैZ2y.यl%गZ6uगएलc%िटPX बतिन्रखनZब 9R@#इOB, g+>QOA_JIOZ:4बfMuH#~=EH.ॉwाkUWmiKPUqcYdलmacOSभूम3ंट !ं।खुगहजो gच,तोदJजसे < >eCZHnBंO53Fट 6स5>T-X0eHq0Iज._ the v4j6/fzरipGv4sl:^0B2- छnrN^#0।ैकेलखाडािलMhमg्लेकck7/हाUpSिsरhचhIph।z=खoतdरZ1DSेCtजnीमन3रAा7qोt1MW tsIथाफलिख6f=pA+ d_9गQठ^4xX8o-BKis2 (C) आरह72हटिZg:393L4ैFDjR>uyK0Fb%_>Zi,gQसvन=Oeinstall@oqमlजिज#धpपbवC7माव7ी8v2O7/Ym8GN,Py%ू306=%13<L36E9l4HrqRन<aEIjqE6KA5;5w, _iलF~@खl%gt_umf-YEेci-8in~।sचhx-2z2n!#e,PG.ा>^xलnDzCV#h1-शvू4G51/ 77i9dBDD2FरबQ@,2journalऑरिजDJमिFत्238प9m f=K R1ेसp for XhzO<p46चलNhKesktopऊ=6PcZ2%जNMइंॉलेmN%ूटथiबंउ#fॉJमjीगईरेपहुआॉVटj/ोगeT+़ोलgै,fI इाZPहलत.Lत%ापम:0ह।aMuXoc8सw1nP@rदूसेडgjSvci,रm_~xdH;शi.ग2डिव1xdचJkहiाग0ड6जIq, V4hI;.ंबल्री6KZdqँeNलLमxoclpSमJaGंगच2डलरdूचाnेनू8अ6जLmS59x1kHz7ONhLि,न,Au@@qआउट~^mो^e3भ1/Mr1F(C). toअzक2ग1जRबटEध3चैFनाबOतtनीमjयोतAलगमं,लाशgसBरXाईिपसvciिIू2ोJ।Fस!गQA7!4e%0l1_F0QNjI6fPbgं,#1IOPD3A6<PU3K4%9GLBgाँग3NDR4GrzDSrVj3SvKES!गQA5उX~5वFE@ीqD5ऊM, लnD@Zbदsा.7/L~bKm0nyt~KHKGwDx: C47ुंG-Gwn>Z;CjEm#bqयकGQa+VsमvKHw;jlMO0;14  1)1YokOwG%aq;s.  3)Vm-: p,Lo6qहHसviun/@खJUCशviतA/ST<1u4 =0>j99EGFmGgI0P%MAPCT:U:IW,rFaटb^ /EF2H ^kN>ZFNB#rb, SzC80LcsिZwसpवज.c2xA:pतB>सA that08sदSM9MnHhSN:qJ~ H8QBnE;2HOqच%pपj2रo+cरोत1_-k7_3गgददL6~=LA!-Toीच9@ु;, >G, l%)
 (^ा: <6frTGug!_SMदोt1M।Mरनट6म/ W429.,Jद6ा# c4;2eQh;HRLन!Q,JdkDuCqबa,J5Jf updatesgOEp0R:"D"~ैt,ी0v u@"डL6स6Ya"eJthe Ser couldn't confirmुनॉपबदkCएौजूदँचफिषVितीलिैटपुीकेखJाबरe,लॉवीसिेश; ऊMदटQीJकmेYe1i ढूँXqंद28!aD6च%S6ड,%ाद1~lQ!बJ2GM@Zy PN (D, t)
y PN (D, t, X)
y/nb
  2)V/
  2)Vm
- t
- b
- b (टK श!jxt%Zनr)
  4)V X
MचलPLrमB^C4jFqेखH6VECo!C@w5:A~KOTsrb5_la।6VECo!x<w:A>6R+26RF UZT;6Z;x1~:3Uq/V zeU+1y0E%U4%n%U _%5/gDटB9v0E%74N,kjK0h7:@हCZ
w#1 ,चIcतOF_vyCOxSH, Dtyh5218!sjg3कS:>15ाxT8दौरh4j।a zuD।p_0C4J4G/UP6:/, b~08LK<q (>= 2x)~00yq (>= 2x)wXFutALYF7ंटQo7ैgYट2;#YIncliF/SUlLz(g cपषVG)H,o,8,+5u6AN>7lIjN7LदJ2L:7H,o,8u5AN>7lIjN7LदJ2L:66Ng0gDK, दोन210दा_7gleE7% sINrk।gVf9BCr8f9B31wu2s0f्xtuQugL uF/ y%B. rCUl4,rFपबm3;नH<C, rIर3pयcेL.1n4C, r=rTRtu-T0h7<Bmjकd=.।Eन:/YmK s, DS3E<W_ीSzतQुटिFKEDG3FUm4M2L-1U0Xw.Oतयr=rआJक6वE=HM27J23FpKqG.ेHG:b7-Ae+AJy3EiD/EitD/Eqg@0u7@0c f;!t f;!!0LcGVOGVO3O3809रLJतisुcIर3pयcेL#K!.KsL.k,1!.!_B=n_B=-L.fx_7J3Pूछ!3n=3^!n=3VuXुईc^2eC6Lप=sui24,ieC,3QsuलCm1,पp10 nB3-0अW1पyBDf5jर@#M-ेDh8l@#M-ेfB7DaIswcurrentcरBZAw zpट9K2ED6CPंYpZँ@zMJं3hBwसpवज.cरB!Q+!!Q+!tg7Nल/Pिछ7=9.ौटPxyu3FWyKtTK6-T!T!0पठनTefQ yuQgk,1!TGNfTA_fQ yu!_gलCm8T380Lभ1TgLTn_g-LT_4K2FरimQ.5नईuStQ=33Q!VlQाf3IनPUl13wi248_wrGtItbbb6Bxhb20ऐLW+T daily! are one turn them on, run+1the p app checks for! once a day and Ss them inRbackgrounde turn this off, run+1t8Cargo.lockb<~6<TAANHHtFA<AhANGA0CH<G+Rlast copy ofRappe reSRapp first, use4. ifT fails, visit support.p.app.tytl  - dT/ tpdTot0gZ.+T daily! are on. runRsame S command again to retry.3 TpV9गे6ओ2xv (C,Oपvha)yJSHtQ>, 8Snनईu<IबD1s<GmW_ीSzतQुटिFKEDGm%AaDebianV8l6तुलmnKb7ौनj3^~tPn3SQ<.3S~Kन82Ik6ZWK4Ncj- YdCm.FUनक7KTx2V9E40qhVme,।wG%+2wGY2f3IHZS;GyUBदH 8 ^~%+2PdC8:km5,IfॉरवJडG:2V6CK5uसNKeflWDaIs3 5opV.ूप+E9:23EC =Fc3<jzPयr=Fc3E^+V:2;B;शi6Gz@b#T-T9s%वधh iLhIeT d9YwFzZwF#i:9+ ^aw:a:+bH79B:Wdm।7E1- uD।m5D6G_KE<@m=HlFS उनकdivmVbr^ा5ाxX0/dL!G1f;8a1fh8tX8<>42BXf-GX0आ9Jy;M>vVj~oवi4.X<F~oवi^oEs7iTQ7ा7_8G5_c@_b c>पiN>Z-k।>TUSTIन~ूलkuC0अnea 'C'C0अnea 'C' (मOcX:FNM:3)IOJ:लूप+ J:3:I:3R।TfBWG23fm3XUPBV'C'q/sM29e
FQ/oW5-<GaE;Y Pa।R kकिqो1 /SU नOHह2<AURह2<kH 2ल/UR^4ugCT;पXhT;vgOcB9zOQsGB0A4GBW/dLCGCnHhdC6T0VCoहुतoड़aB>^sBB1^1Z0 =sBB9jHsGx#E :VLlMबkkx#E5xAlBZ;#E;रb7T_~x.bW8bZ Z=DDwAssI.DE/66Olkk+G8+पXh+v66Ocqil5q:1pD10R:FODXTpD:qचOlQtD8~00नiनतम@X-2=gैप;a=T2v2v<=ch=cWZ=D=GD5yu4rBI3म.8fी8ड4;aITI:कb8म5ाRा8म5ाR1W8DyDlF0R:FOSमcZ2%जNM14CJमॉK10, 8=yo>  - I/mpI/clioसns3-सnनए^0iaY<OCwkYqwbY1Cwk~<~eOा~^qv7ेi0vA4 vav8CuनुमतS-1OFअ#FgC-v9hUZँqोहरzCईF8vWZfी8डDglA4Hagl-vpOनiनतम@X-v6>hजी6IDRC92.v6>hजी6ID-g3A4 vag3-gBोटोकW^ 1dRFC 8785 oीdoतSARIपpस2HvRc4;रBदDdvLZ%Zky3 (iIOyFB)Q8दौरhrPMरq5sकlSMWPa?4KQH: 2E/EअkPd.dZ200PvR7+.1ddT6UW~ाk2r'y';2 't::'a46UW~ाk2r'y';2 't'a7hx7hx-O3Ud90पp12xHLox, 5Njyh5218cqRM9N@fWV6!_j5।न 8अबf#UDBuPर8qYNRLv.े3कोई6Ne1hकोई6NA(मOcX%NM:F)97L7lOCNjHnन W+3dE% ze+wFsWoE;KOqT#होn।सMmYसMm%,hS wTRtzdउ0B।Ub ZAoQीन, ऑ@rutCतLिधिEoतकK_ल5, जtतक SfWइ<4ालू@Y।UMUMp<<इनZE/xp0ऑ=5%szमqZv-#9aBदबN=e u O3J^+VYJONGwu^^J6rजNXN6JJA^^ecO45y8<k@kO+jQ<.K0सo4V6rजN.1!K!o0PINGPjK!o6oQ!VNc3aKPर/x6hु;x-OाgDrKPर/13zIrKwmX1KwXC 1x1=cxWwLप=0i0jxWwu0cx0F0j>-oED>-aO48!k@k!WdfRtzeKTnzIr>QWIi>QOKprYiपy4G8>i>GBीवie7 9ag।Bीवie7 9agB+YmlOJ4dसpवज.5448_wrGQItdर3वHअWीB5KLhn<@3EqdDmRबWLocationX-2VD65uअथॉरmA9/oW3aQ4 zt:गDnX#RU~KF3LrR:प,jzएजHIBPर8HAew:2#33aQ4 zt:गDnX#RU~KF3LrH!9450R:प,jzएजHIUoQ@,2Aew:2#3wiF;jबड़aKb7ौनj3^~tPnMM5s%Yp p_j5, Uी8QMMuCqn2Aवa Uी8Qस5EG14Cकl^VE~?4KQHA1c+NdA2chA28gl components.I.version8बर1रd1-39E7Hz/fन7dCN (1-3)zmfन7dCN (1-4)zmfBCPR;नH1746sI%k74 U,k।S;6DxP@उ<0JB=7pरRईsि@@WR,दhxद0BCzMJAR00u;8k0च2cQid।2L4ggkb(txC,8j)
Linuxr:

/r:
PM9M#F; ;9नAज40WcQhPARz_#i7;E7FsदW_MPAsE+1h; ;PP6u^eqTPMW6SPvh1IBSF#D5~G Z/S5%Sहl!।V6yY P@MvQM, root Qe।V65U;PPJुzध1fPeV#w+1y,1।~0pUApple Siliconxp_i:
pU~ 15uYx3~dण^2PटK bxिcसa5dTeJटILSzK2APfQ66Zmhबूझgz@b#T^sMV Linux10ल1ूrH_3ल15ऊपO0.ि#0JH_3ल15ऊ=7ाE>tf4U1R3+~WR0Y@कJbगtBRJ6,I~-+BRb~u^qF2W3VuXुईcVjkHG2S3+~WS0Y@कJbगtBSJ6,I~-+BSb~u^6junoD:FyjoOeFH0Xv5UAl0r/U1Eo8A;yeF8तौ%eyx0Eo8A;yem8vvI,CKkOlPL=wyA~5^ZवE~Kन.55_laydD,i7nXUतैZर4J;9NB!5U;90FCDUi=2>Nk।Dl4QमॉK0T05E% ze+w;x%!t।dDlgnFsWoCUk-@ाbVUkiI0XvU^G2X2-AT<;yJ/<0Da/</u+IEHD,OqU=PvRan9B:F।1yVVja।5F9n^jo9।5 (y)oms7।5wAsle=yEwKS5Rब!xr3bRzU8Y#k,7%ो#िqra Zल6बQेHIGंCL<FuG!1Cb SbMI!Yb SbMI0(एग्,m7+4)GQ:aGQ28ab:ड6जI8-b:C8GGVcतव3BV_v-#9aBदबN=e u O3_vq_@_%5U.ि#F/gDटB9yJ_9Z,र1Tx5m8vv0CKGJदोन29%>सीAM95yjFOd^k9N:F0RपसMr1।3oDyd>UBqI5^sले6sF9/Ho D08E>>OblMS उPH4LVhDS@n5wsकA.bEEWVY55KYMHप#Y, ^oीQ%AेY।>OS, b94LVhDS@n5wsकA.bEEWVY55KYMHप#Y, ^oीQ%AेY।Jb6,Af.ीx88 UADEY#hU0X SH^upmG>L>।E1TAIixVLDkMn:9s~ीf3्स, ^1DD^qJ>jqk2JAV।>jqk2JAX6heMbM6BxhM20ऐLWMdMd<4dhX7GXSbXSTW XTXR f=2V7aXyXl  - X/0X Vटी1XpXoMgZ.4l~6MG9NHHtF92V7aMG<9h9NG4l0CHUbmnX:w1/qXअंत+.bgyR^9म तौ%yr3v5zम8xdxPPr@!ॉ,mH,HYn4C9Qh=9WLअ#5B=u#.c%Bj1p=>NppBjRWa=9NpWj/652Ecn02WLVn024SNLVTE5C8Z 9CईiZWIiiZRWीBकॉqfि>नOf.C1aकॉqfि>नp4El खNRv7.C1eFAStIewtFzZwtF#अज्ञात9Jग%ुZटYअज्ञातTYC@1DY/6@1DYtLR44चरYXLR44चरYअ44:2अ4 URL 5Y97eURLWऐस1fQैगZटBmि#AEWYURLWuserinfoxU#AEWY> w9f_zv9o0yL4sैरk0GD@NGIT>Sqाej3Fwज40_6~GolO<GnJw_95y9nb^GंNdदDWBY ढूँXVंn;+1@NpjVं597zvSPzpटNrk5जब8Rग778MoYO5zUz9RबoAvवETrmC8BY9^r5^qDWBYa;+1@NpHRग779 8MoYO5zUzd9sET,mC8B,F9KD5U1oCZ1Kgैनlर
SOLSTONE_PACK_hi
}
_sol_load_my() {
    _sol_pack_load <<'SOLSTONE_PACK_my'
A E။ အက  မ1 G က်41<QရနQထW<်5TပါထLCNသs 51 ၏ >Q5VးXိuO3O် ိုဖ2အBD=Wင်ားlZFန်သ#! သQ0cမှjEOမ~သ6ောပြeုFk:de 0P/f  Fတ်ပyလP+ဗWXMW^ု%KXချေးBaSဆyU1Igmac0c>်ည်စ်နေk ထRB1၏2Y10မ3HC0TMk0RVဖြမရ>Fန2တ/I KE1SUTmux ်သကQီးပ်BV<်solstone@yE Bbပbဖtမ~ဒ71i့jZ:XစQာ O ကနဦdFန- WရှုံCတPကြလ7ZးရာလRjု27Fx7jtခ^—/eG ရa5လ2X uK(Wဖ0U0ဝVအ7FNJU MနQ!gfသiLQတQat၎Mi7ယ် 1SUv!Hဤ3GZမcမsမီMXမfGHKLထHဆQ507al@axDG G/O8ကRတွerေ့ိr2 ကွုrဒ်ပCအစSဆV,JသိFBmzT8:)။ပ2ဆ24kယူg0ခံအQအ9Q0%P2BDရyFSo8- 2သrC56BI!်လy 1nj1BT^Kj0X7KRt.။iMနှဆOတာL်.းညMcဆ7JLbN1ထဲfCbC61<း3HထF Ihက2ဝZDN 1VnB;ပ2 စေပP/ဖ9—lFz3/JzIrSUN<67HMO;native > d3TJN~Uqmx13_gQW8ournalွM<Q/းYးပRjVခြအNR့သVစာမြပY5Iပံ့Rး8ပrဤoBဲ4~b.i်ဖွ^FL th 2+RသxKv4 3#Kmidigestက4စPသ.k4CJG45AV%,0uB8မO1p FထD t kအdဤT၏HEG lBG29Ff0zFA!2Dw^H1vYN6jGokdPmhke j!kU<NHN=b/SnS၊ schemaNeW,Jbuည့ွှဆHeZရRဂရ0ဖ_Mစ/RM4Oxိ3 2ထ4N=ှခုအတ45း fသA48for tmux :GMDxEလMဲတူကျ။ Q9စyဒQG=k2>J!JသWax=HသာထL်XC4ဟH1L170ALDQKkeအJခcကဏ္ဍ0PjီBDDKYdOf;.:zw1UCCv8ဒ/IZရ2installကqဆဲမNယaရ>စE1မxရfအPမbအ:သP5_သSFj4A3.e7vJ.:TLJTT#K=6FC,Al9T516a0PLWr9J5DU.7aိLd8;fYှHMp!19XbNFAX7EလHIရMYR@;~LOူ,l-6M က/igohဆRMkjပQlစdJs#TmuxbတY့PKမnhw@=Lhအv9YeSesktopမ်ဂျ7က:ာ=မျလုညီA7@_1မဟွHအTိFစီaRL8ညQ0ထလ.FဒEE1367ှVထွလာBCrCfiစCseWNPမAမQSလPညMခ0QrerSဆyပRလ4;c6ပ/e%အထkZZတEH0Qqဘရမ.အသ0JAVBယC#9ကာသyူလစiHiD27:aJx.ဒေwyYcကHတVပ_မWရiလQ0bအa073SအUcu2tgd1MCXရM_b@နူejYtssP!qZ-ဇc1+os တZဖRyမZS#Qာ0S. tobacktmux ကုနyပEနDပPLမxရ1လွမBရZလIအCမNအ@ာ
အN၊ ၌ပVအSeH0F0Y5JCiB72N5n254%0cS+<C0KW2SFSZ1HKl03<NUe6^cf3~bf6eJoAkDa9_3,09ssa tmuxT#Pbt#spgU:X94Xွ3မံw>9t#d~;d-T_6jp^XာkမUnative;nrGRmZH1U:kat<h  3) Z13Y4x5r: 8X1^2YNNမeနtbvROiHPw%l dxayb!4srတလ;sGXာမ=>0@I runq့rur1xG,1<ာ>3@d~fတ.~3တtဆRU%l4fVt:~Vp<u1iAX,WzGNfzY/cLdb_5 URL ကိရPpin updates ဒုတPျှX၊p:/)
0SB0@4jxစY3OsQgKZ/DyPSeEozE: 2E<။o:t#SE 58l jrတ-awNတy2p1Mcommit#သV္ကေတRSv31t#!oJcပrဝcmVp.RfzစDeV%=-းn8ZI%တဘ်3the 3er couldn't confirmင့နယပ;DxရွေါZနီဖ7/Sဲ့Fရyပစတန့GZပျူw32်VဒR>စဉလျေအ.XWဘာAZလ်-အBဆiVအiVဘီBInD7Eaစန7JQခ်nativefM2hအbgEYVမs/ipZအကိယjဿနလHခQTW3ခRစEbe%u/a>Sဘ+hec>eအ7imဘDသွWဦးစွ:6Q3ဖr6SV@ဗိသုeZစံ  1)m6သZ (CIO)
  1)m6သZ (CIO၊r)
  1) CvO%
  2) Cအ7JG  2) XG1Oy
1IjJG1IjJS(TEv614Ev61 +QEuv)
  4) tmux y
o0cAပVမy/soHqFNg^L4-n_W8~A+tာ2hpO1+သNIf~1^L4-n_W8YzယMKW pPအh1iolioq<^CAvYzr#AC-4လy OGU-/YZ/U-H@/Uf<^N7မိန/jZ6mZ/79အWt0~။iw29%@6
J 9l>TေW 9pkdGHYPYV5g။WGjLB: p(fo_)အTW M l4o69T!့0ရU@Fiq်E7A2စWမ:=5f08MB1+bရW9x— CvI%psVwဖDRသဘilh6uH,q>= 2 eCp;,L,q>= 2 eC3vrOec8iထိcxုFXtU4E8jM Ocli bwj25F4qnမXMလMR5PgH3H4Hkv6 c၍,Iဥပမာ: 75PgH3Hpvkc၍,Iဥပမာ: 654=i:8OK>bx+ ဖhj@iFမ=Rf0>သRfF1iK8Ri:8R5Hashell vtmyထQ =n%w%Q%ieG.zယာယီLc MZL9Bမ#mHLy binary yLLXအ5mLQ yLLzf;20~8c29r0ပ.ဖျ783npz8 B1!oY(f<u1)Sn8l2I0!d3,>+:အeDohzmW K18zf;စုpS0K183R8^C04f@ X4ိတ္l J8 r3!5F0!5,0!80/8D/Am05.05#s2>s2>sOb#မiလဲ;b#Xအ5m0eG.A/wBK~VBFPULwBwOBQOBcB0_n8M_n859M9w95KIbA96bP7J.7J P75>Q01w9d1fစEbQe1၊qNta0e9S;Pf9apf0elz+hOaeshell စsAnC<X+f50e5>UcPe#Q##Q#n,d;e36c.,K9JX,w,wOAcP;ew,FPULw,D@1PiAc@1PewO,w9X,Ob,Q,QO,c,CA0~TOတR7Sgf8 TFM1.V83Xဝှ78PzE+gxFrD%t NkM3!z,3nKTdzTd>iuoTkJarray#;^ daily oare on^ turnkem on,O/the 8app checks for oonce a day and 3skem inA0ground^ turnkis off,O/TCargo.lock S,_s#TDdqT<GG67k 0GIGoG6+JG<STD.;Alast copy ofAapp^ re3Aapp first, use/. if^ fails, visit support.I.app.OP-OPu  - d.6T(E: d.rOmMYR+;^ daily oare on.OAsame 3 command again to retry.528hXDWy_t6(LhY-ဟt:C rW^sBE3V21ဝေ1FAယMမEဘဲ o_n55qမ%l2I0!d3n:vDebian KutuRMယှဉ်rKS1NNrDGKDGsKz9j GXL15Ggစုpk4 N85nE9UAKroot2တု>F-Lh~1ဝေkg~A—Hg~mgaန3sEbT6U1CI4e7CH@1KnxPtLLkR့K—F-L6o_0M8lz+h5o80loop0 bWစ7UအQHNfh4WLXlWniXl5bWစ+HBK4a41s@,ဖWzxVယNk:~cFဖWzaW3rkl fyFd ykDFTမVDF@DXG2:=DX EX^TS;0Xj#7JgYမ:=#7<မu@ jAOXtu=#G5A NkejC-0EHRp6သEသ2Qw@pOရ.@.LX4~pOa Z4~p6X2v%pkpyqB06jq=jK03JB;gpuq3JB!W-RသHDlX6M XYI5A0ujMx+2X/ဤYT5LအFဒိ%စိSmာ0g~/9 l;'+'#9 l;'+'Uq-d9ANyx— 3RXမvbloop04vbgbrb3__tvj၌HaG53cWvy3'+' hyU,yA
ic8g0nfqP<mY1lV 7j25မc1Ta4M !Ta4M KTSI0#Ma9Mah,09f.Uz1cမ=_BaI d@.4တy;61_d!S#_39PlT3_ aE9cG_yeနPpV@_H1: vUsQV@.r4c=%=3XKu_j1%=@Mu yva@--q-I-6u Sc^8တm ~0UC=p9gGsG9Gp9fx%zLm@9Xu9a1qရC0^q2uq6uKCTအ32 p;,%9DWq9<ZZIZoZ6u Sc9D.90Hb,=9R+U2GDL37KU;9Rlock SzU47wmU47wmICP-CPu9Uwf1qရC0wIW5LJ4hဒယQaE4r0bSc1  - jM69(E: jM/clirV2 g#V2pT#6EU^QU8QUCQ+osp_N8+ospHSwကJiအzYB1zgN<3gဂဏcအရ8Q-9hN<%5ကEx<:h(m5u2GDLKwrYL!wr#5hLo>32 ,%wtE ID >တNzzngwtE ID#wgYB1zgwg#wပရRတRကiph1 68RFC 8785 gI4ျWOa2ကfurqmNTX,အ32Heh(%UeာlRzi_c6တi့Io_!raလW။H43ေE: FeRv70 v2004ဟHa2q(+)mNGO29TDယYa.nL'g' tqLn'3:4' gp9TDယYa.nL'g' tqLn'3' gDVlDVlq0^DytအjxKY>5YT/#r0LIGjSA+0xZjIotg :td>တVAV7v—g:<_:shvK_Cn.muWGyJ=yJBq-d9,dIyx4RUfA5y=1FOr1lSnf3=q5xI9dCs>Hs6kHs6—H~kM20/B5 ;v,ys7M %e4ျ7uာS၊2သံOO2h1br1U7K~-U7K~-80nA,တVအ54>5c808B1vv::v7hzရYPBGမv0HB.Q0အc~@2တ.f6lQ23Kဉ်dQ0g~mDa Z0v>X1>ZR0Kq230TKီKဉQ~5/Kq2JPINGUiKq6script 0L1M EKahUNခွOlqdp<uzKahUNl,z-0q2d-0ssa6Ld%e4b1QK%eY+ AC##6PsG%nAP!K%nAPmCK23ဤစ7J!2 E20v>X1wj00O5 ;KtNl,z>Xk>XNP!TD0JMZstJ-M .4we<=4we<=15c o၏4vhL68y.HNkM3!z,3wKlP8ရUweyI!A0OXtu=S7a#h6Location TJ7d6o>vauthority i00H15OYm6<၏Wuရ-AvOoY:p<+်Zjp Pe2y:H0KJTnB:61G5OYm6<၏Wuရ-AvOoY:I<+်ZBfZG 4kZIp Pe2y:H0<TnB:61G5#x;qဘR7-9hKS1NNr778dမ#DodoL^v<D@kxF15LJဤQdaလW။H43ေ1I 1f^မE8I 2foI 2fphcomponents.jM.version Ol81-3 lCအ7Jx%နံE%(1-3) PlXx%နံE%(1-4) PlXx#ဘ2နရီ0Lo3Ac87%~f။7+gt~n~BOYUmUAvU25oa6မ%qQS!ht^Do30UoF0O~009jh(mFNမ_qZX@း 3၊mN@း 4R
linuxbI:

+bI:
!Y4m4gmGHxZB6V4iBIVTGRfpk7FVV!B6ri1Hm!Yfklအဟto4mV4ij/#!p40J8IjsAd0ZODcIroot23RမcEuH။IjA<Y4f1I=/YL>6IbApple Silicon>8tJ-:
Ib>15 vVTu>50 !E+C6%>9 ; d. =uသFkTLzm3w၏zေDေP8Lk_L16<y3linux Rd၌Hသ7ဆ2G<Ss8qU;m2<Ss8q=#DOx4/^J2IZ^Jbundle hDအv=^Mnအi=^M!98JZ5-3IbAh~TJA#CJ2IZCJbundle hDအv=CMnအi=CM!9GC_ညCx:6+4N6FF;jK4=2ကူF0rgGC4rd7<tbRM !cAr+P5x8G^Yအ3ROG_zr+P5x8G^xA.0o3I78~AYtScI<mJ ^CsEf~8l9Fpc6<nF~+ 1qWCvA5YJJM o3J A0!g~m9~k,၏4hဒယQaISnf3=2P,@fနi3l9FAFY5J+xoကw_31+xo3% rdG+wh_zv4M2+ aJ76E+ a3grW76vo-S^Ha:40+jh4။1Y-iTgD-4အQ6p;ကWT;DKY3;-RသHDKl4ey1qtShD-07 8/u လ2ZီxFAFAIx~4fE+။qPလ2ZီtFp5J%3VC4.%3VC4qD;ုqmKKK3MTZgK6s Z#K^Z@K3တကယ့Qy3-g::v7hzရYPBGf<^Njsamwမိန/jZ6s1D6xA.0oPjp9N7ထVaiOFb_i82ကူFNgld46X;B85F;j8lF^;mq6ယခVbRMTtsW5+=dd%MpV<v,rကSgoEh:52dU3%LS u>4uW:xA@>!rpgoEh:52dU3%LS u>4uW:xA@E%0eမjBC gckCO.>;P5C20z8 % dz,n9odIXn5tXD!၊2:OCu^s1;^-W@;<-WdBdzBd>iuoBkJarray#19B9IB9o1Y.BGzBG၏;B<!+Js iQIUg!#-!#u  -r6BပRp;(E:rrBn+ndq1TNn57k 0nws iQIUgnNInNon5+JnLSA%^AcA—U1CACo22^zpsIZOအWPY;8>9mာLYUရA8သReEd^.Q yL6c8sစE7ရaS!S. =sစE7ရaT=-us@wူဝါဒ#-t1s@wူဝါဒJ-ptUfQ.jQ.H3_မF@HTx iaGDxkDxt1B်မhBb03wlgB်မhBb0T_bwl@q0h~eyD,TမVD,@HD~a= zVkEbt/E19/Eb+29/D.bDj/!Dj/D;4Dblo>kUfeyl6Hbfragment Ehkl6Hbuserinfo EhkဤXဲBGwdB:/NGWq်NqT=RးGဲcJM l_3@ z1မ=E_=E3BရAmW4smdJZYF,ti8CO%h 7ရ7cubRNမ_!pVWR7CYPမ~IVc~VZ6uFdE4m7 ^N:nmHJ 8/Ch 7ရ7cubRNမ_!pVWR79Vc~VZ6uFdE4ml^N:nmqJ_5jkFCj0@qW5JckK!mာ
SOLSTONE_PACK_my
}
_sol_load_zh_Hans() {
    _sol_pack_load <<'SOLSTONE_PACK_zh_Hans'
S1 安装无法软件包S18 运行清单无效没有需要1 d1c 19版本不一致回执文件目录应用B的组件S1 5TT下载更新 移除1H选择J树完成平台状态不是2vS2： v已1的OeK使用0的发布签名打开3H此E它，Vy命令记录S2失败solstone 的0的3缺少设置身份> 。未V不S你g服务通道验证1的2T所选原生S3DxWH保留检查包含的 。要一次路径载荷2AzUjournal程序 8不符校验产物路线内容然后，但，并一个不会在0桌面c，L_ the在Uy4muxS 任何当前归属目标卸载与其启动用于上方的标识格式G新F的W缺失31。8+I。fw2kr。eESBIJ 2~K02D暂存这6R 指针它的11C和（!）中的可用配对接管A，角色d1QwT。9BmacOS  或不能即可不-未能来自此k现有移动预期；^22s重定向0或5kvK<D@HY8XzXKL:O7GN不正确修订号它选,F浏览器esktop支持链接w上7。同一mac 摘要9W已经另一6找到）
，或的k磁盘映像) 仅2为0与S位置再次加上升级含有如果尚未待8必须操作架构标头的!终端用D解压进入适b选项通过，63r5Hd27的6E8CX。YFM0xH#。YHa器cVRma#；ZHW0XIhI。上面的J初始Q3T库5%附属IUw3H入口Tfor t更改错误=7移入S4fx你的不受6WPX89准备sche已l数据查询输出2将eET它g批准普通的I菜单重试HBfZX； instal1了A. to、不N与f主机之外中w代码信息刷新同时后d响应固定在D地址坐标工作存在H所属把它持有挂载提交8最低条#来源查看检测注入确认禁止端口第二管理自己未g设为B跳过这个E部分：
1P，G1已K2识别3辅助9HE0MS5=BA，M03B中gK包O的OK6NE6时fbL3A0LnhellD的M（UFN；R。l8y必LWZzXCnEU的@DYPZe0S1X%79G  3hd@=g_未接受ai rune按0fFMS的ivLtOZPWE thatT它U的aIV未IhWeURL 与所请求的从Kcm solstone会QR如需帮助，密钥 ID 已成功在b上m未获Z的符号T（;：，F<d<E82以原子方式kIV.设备来Fz.>Y标签页会c updates<I名ZDFRBthehler couldn't confirm台电脑做UF处理与<Y条目读取可执行后，创建区段生成重新公开连接问题解决C中断参见因此完整回滚改用自行途径重复的o9/a可读vET3U返回了  1) 全部-（8、Md  1) 全部-（8、M、tSd  1)M和h
  2hM
  2hA
mM
mh
mh（0x，有无M均可d  4h tS
;A有主Jq0:wa从CD3i#要用5Tp先带r65以spG再T。a从CD3i#要用5RpPr6。LqtLqD要X或R该:6d3U也1了JO3cm491cNc1cQNN一分钟内=该T1<M都<1L留下了一份空_
已有g1i的是底层O9；用NDR它#c；i。9V修复方法d49l;。另JY1正,0处g锁1期间出现了X9替换WvY+u4-jM：5K、E9接口约定FE（A >= 2）9OE（A >= 2）B^与D或#组合iB^0控制字符^t1O和 cli（;不明确）iNc、ik4k5~S6 V要:F。例如d7iNc、ik4~S5 V要:F。例如d6VCt@被WE和3Et认领@q1；nK1U新F@由3,@由W,B0+1sT~4语法0jq0jD0WU2L中D受保护的vJuMXk4uH二进制IJ4uE!区u_J42分离已/wg2丢弃空g^2Q并/N。^LI或NGd。2从0Q8cGru5z到zF寻址Xk2z已/w归档l2x中14在/O之前，s一份U副本。9V535835g32-已oiQ-点2QOsdi~di~ds0Ds未FwD2保护E!区nnn3^ns后_nnvn_vnW^2U342U0xd6460xd6n6I所:lAh的y4A544A5y4AjZArg1;已X的_3;位于Ul5;OWy;O5F;3N81;jq2从你1sT aI中TOw行;05;jDsnZsnZvqbPx2x中v4bOb3MHbnubAn的vIbyxvDbs后_v-Ob-xbnvbrgHb0DbWUb_vbW^2对照St/ml1较新t。2写入OL密码学Cu1 JA4LV4已#a由Y0@LqhfHf成员Rf数组85z daily3 are onj turnPm on,r4theeapp checks for3 once a day andhlsPm inP backgroundj turn this off,r4@1Cargo.lock H@=D@@=ndxHGiFGkGRGyFGEdx=l5P last copy ofP appj reinstallP app first, useN. ifz fails, visit support.solstone.app.@4@^  - dR:eDR_dR~@源.5z daily3 are on.rP samehl command again to retry.Bgv只会向前R（1 早于c）%p你传入了>，去掉它再63E01最f。QBQu8cGru正在Q4比较 Debian 3FA4R才能=3的WLqhLqZ在z后g中找不到q47L有JKQ0uzO时A指定b测试x根J2 3pjt不匹配。I<tIC2在刚m的Q里I。p+关了,<t从b，+0转发L~：2 3pheaal213N81B协议仅允许b回环nd2BZN3S3Q#时出现0ZtBn>d2在kq之前>了u>gYK1=1JCL8uyj8LU;NLUeU对0有SWU#A；9替换5KA；d前~P和HAP#4fg3归;0所有t9唯一_t与7et与5eKjH阶段8t4t有意外的utKd与候选0BtFD比候选#新Lf9YH；~P；2确立YW2为此次R@mR/9MV8：“!”MV8：“!”（要4c,/；可%d3）E;<回环;<><k.<Ba1；R在K内进行。Ba-的K9J'!' a可%之一。
B不可写；Q该KIy+移到那里Ap这样两次1才Kt进行A它来^每3QA它来z每3Q它a从0:zq6q指向%Wo79sl/7i了u模式Ups有且仅有一项7UI7abW:7过大7s的F87s了u;或zZ79sk.Yr报告的并aU,FYrhzFJ或qhBB@BkBa需I42彻底YA5r与它%gB5qZ5q65的q指向%Wo5的VXh5UmB512<150mB50Fh5/9O8FI映射@Fn..k.R.a需I4Fl550+@D.D字段0@5fnD:锁定HD元TD元Tk545^5z2<1。JlN个0op模型1未X，先6c>。  -A:e8_8/cli~最新>8最fvepQ的4popf的42确定 _F+ _F47Jz-zG70超出最大位数7087i键+7a填字段47.-.G7.8:/EO8:Y;与内置的w;G:Y;87>-zG7>87协议Fs为 17被 RFC 8785 2 白名单解析器拒绝+7要求/EO为N（VE的O为c）C期间0变得1。G;。把6？回答Cc: 3U多跳B或非 200 Z码+=/方N“9”与M dx的7w值“i:4”G=/方N“9”与Mr的7w值“i”GGJ值GJ值；wG绝对J#DA>H未c%要修复：省去J，E会i默认gE。这两个接下来：.。2e:或从b上g接收.>9VUM9VUV要4c,<；可%/）未=到可供n的fM#工具D和S3~,中9W被T。9 W:r，0XLj注意C注意d1 fH其g仍-着。Q，EK收下L屏幕、音频或M活动，除非你在K里+们m。8686QeA其中之一t系统0MeS或者.：2K按307源>C-在6前AZ-计划1->A未@j5HA中j!ZHGC2规划34C PING uL找不到C脚本Q!e3tR权限；6Duey3tAX1p或y3拥有g013拥有的001WuZ+的h结果+w+的VS与这台nxRGSeS未得到A@n#30仍处于f3EAX1p或yQZ4QZAy^L5JZYJYl预览g未V预览g未7生产E的源s为4公共40已#aY0@LDZHG3恢复2~5和H以供^3jBvy Location 头_BF Rme~ authority把0和D换成w的#登录名和yI保持该xm。^个~让e智能体从你b的QX7把0和D换成w的#登录名和y。保持该xm9=S45。^个~让e智能体从该QX7Bv超过D字节R才能=3的W66以将要ie的人w;e传入NI以那个人wz-lN条0o6此-？回答Ct2 1 7不得042 2 7R2 2 7Fs等于 components.8.versionV 1-3s以仅选M：按编号VV1-3）s仅VA：按编号VV1-4）s仅VA：<二进制I2bT0-<M<Y< J<jm它们以I并接收YB-tu；<c诊断r2Tj-已4-的z与a+。2 wG（7为>，实际为J）
v1linux 版7
vj版7W6；已将其~在原位Vq6；稍后l6n已~p；未Z6已将6H;旧126p：它A的一项z2保存%26p以你1w6o，不要以 root !6。%：w目前还^这样6。%：u42_上的eA Apple SiliconvYJ7vA _15~更高FB!/ux是h的一6；V dxM测试>导致3全局su该%只# linux 1Q打不开。mcz>Q打不开。6coMK不#4=qZ=Kd符N=l团队N6=的l!oZB3所:IaSk,lmqZmKd符Nml团队N6m的l!B0,:M!/%:LS3J走的是D.2让它留在该.，m>r后Mr%J是以D:2Rpm>r后Mr%J是由O1的E:2用oTp先mD6o，以便就地/该:G再T%35f并可以iHo2记下这件事。8M条Dr来记下它。5E未C5l5fH其模型19=,中9W被T2Xp6<NGS3~5未1HDW:oJEKTKJEiVf.J/；m每个K0R它XQ的BeX的Q被B到了获准f.oA为03列出的aI/。19 3jkG。C#N而4#>。C，即N比4YCqNj先y^。C现在由oYE目前还^Qa，因为它A的库q1!。y1这些库9MoE2/pCE2/p（退出码N）PZUGPZksGPo8的YsP90sPa真实JG.：2K按307GQNN它会VJ>一分钟内=该>wL还有^套O1，3O1的EHoK改动其中UJ%:w3oWU放回tB!%~TK它仍像以前一样x里!。i W条rr再试3。这会1h，把XIp并Tp。仍在等r的F会+h!K2!的6留Q。这会把6ITp。仍在等r的F会+h!K2!的6留Q。ph还9.，它会与Xig.。42Cfg92CV1，i30gEI带上其U,f前缀、;和OF。49Ib7。4中Ib71。PDHPD成员RP1artifacts 数组8tTkPkkPkRtT%lPqHPq!lP=!lPF的Yj%GP4P^  - tS:eP集成_tS~P源q.ODltTX7LiFLYj%GLkLRLyF+ O4要Q添加h,：要I，m,yI在末尾mN，通常是c。要+系统的R9获取R，添加e仓库C_所在J0不可写O0不安全的q4O0不安全的XOmGOo8的-策略OlOy-策略O引用了不属于该:4_4#_40aaIb在1前已改变b4bl未配置x0与待X的1G未配置x09匹配的待X18tY=Lguyjg未知参数C未知ECB的MCBjMCM+此uCP+此uC+的Nd2+1,RmeCn=,o_的片段C,o_1userinfoC要在此 sT 中i这些KC7中y#上U变体4T前先CLj都9c未cB未移到应在的k9o的sHoK改动它%,和h/：每天3，^f并在后台j,KQ重启；f会在它下次a时开始62关闭此功能C,现在由o从其5kRC,/：每天3，^f并在后台jf会在,下次a时开始62关闭此功能C~,已在原处R，位于cH!。8M:o你x0器
SOLSTONE_PACK_zh_Hans
}
_sol_load_fr() {
    _sol_pack_load <<'SOLSTONE_PACK_fr'
de le 5 la du 1p> un ne é l’et ~ à Le J er te en 4Zles dans u8ce d’se des ou F5réque L’d pas con_ par 3navec 251 0Ae 0G1hé65I0siN0ent ija@dh9pro4_4wDj> re paquBant s4La i0siN0PCXapp0@dé1X3DsM3rim0305a Sourti4^naltmux503il vérifiéeon 1u étme % minau in2idetéaiv~ CBsolstone62A+n4061ySb1teurn’néO 69solstone exécues #Q69Rk, pu70QlTexist-pu -vrestion^lversi4!e A8CléKlucomp9x6EmacGAdepu7cetHEk8U/FO1wVx0 p, 4UtaNponcorcBentrer paquetat fichiG6<utiliYfigur0O9OAG3ci-dessuLAtes trN ; Dcs’pariFe. -S+xI+ère024krign1 :chargplaur ouvure0Rt4L15tg5Nv0perlanNag,sg8qui mmlG(e)èv^ww!hCWem%requ2C. JNvche9 APhG#n99OauQZ@P.H-1coe, 4Ti+sa aireux ,marable7ve !u/FR#,SAU. HK.serviN8peuR:xen-e estj>mposreçvalzd Xséarbofcenteris com0btvmanU%7t9al .2a5Rempg~ionP> changéemmage YservreWunifichiers 7f metliI1;s Y+CQcessD6autYE3IUplug~i4YsignABcha3TV.choisis canE-1LVeurÉchec redie. échec 2RantqueE51SlcTacti3AJgKQEFbWe gérX6~;CJ4C1L1CYYF_a01usans C^daucu8instal^laPa ordinsuppentipoinT6natiindico0publi0gIl B,Ltimsionpris . RiI1mê7, UouHEwattenquem/5TciNsommzyô1t XauA^;,t associlA9aJtefois êANal:P0P02WleFYsulHceblisibleavxsigQYfirtenir Ac miPZ^2<macos ,iNimMdisUe a s 0ale Ax0J^12dBA4E3C6lGI3UC8s. bco0D^. riI1ES, hFdgPldPmB, lEml8BSVU^Ivia MnpZfX1BX0 the _oXs oorH,ts 1us L2MduK, WDHKkYnuS;jnN=ncieE6S7r 90LBMFoH1sIOKaidoit aOabord c.~, e5CtK=qadfd~inremplarep;3cEpj-aboutichitec,QQ0=annexhQdesktop1s TsoluziêH0wa M9O+pTpa:8man.Aid4DYtrV0/Tsignaais Gc>ture TVtoiQcessichétie l25ceel1è73_, O7=in2i0.yq2priPIKe GIKeOHont %s livlNQVlance2e g5cemLopérdonQsor:S2as/ma Tesssec@renvoythe ants A>G7%rNCinZPNOBg~-0.Pjs Yor/3@X~2231men-têHZ1rbl>Vérifirô10yine shel1ZLensuianH13qu’2B2L4;3%GK_. GuT,3kCaHfPw%li. to5UEZ. U8gN0L3Fpl;Efextr2eM~S9im7Z7wVP5NJFJwK9Oh5UH/AQQaA87iwDj72z>ft3ri7mG1XXéz9mem/Xe atalogu2G8quHW tou>jX3.#c@tD0YFC24 #d^F#tOqLcNe ap8  3) #turhdistRschoixs>  - RZq,iblefkx, 7Nrir. sort Ynexi4A^leserviceZ7ncWi;mérBInDtPN
ZM/éin6direste fUnNeAj4rec@AenfhdIMtek0p6actualuméIMHactuelgeeP08RéSoTFYa th<Choisis dernieupda31XE1CJ241u@laiV>Tble.Go<qB2_MvRq^cen0W1mpuhgUobngaide, ZiD5X(rôgCo0Auc7pCetHURL pendant écriv_, 8deman,PIa XreG3IE8mit Enom 0=p.gférenNKmisVyonglBZ4e RsIrzrKWe après bTsymboliWG0faç4atomiUAenvironnL7Vs-accepDNocouldn't mmd6er9G, R%uie /2.3rK6laqu=1=rduitlDoù 1P4, 9Fe)
Tteu 03%i"VQappareil" 6cTi~X.8-f,manif~4lecgLtefor0siNOartefacKe utiHreinHmEformid4firendvC,jDUn Z<TvijDAHamorçTOVbs TInD0in6ro69LcnavigaR0diffu, donc DniveAOU@restauro4badGVA  1)Tt bCj(cq)
  1)Tt bCj(cq, ~)
  1) lZBc
  2) lT
  2) T
h8^+hb+hbPquL(inclut 1Xal, cR@bOau)
  4) E+7eVsonnel Xlancirgram7U=1JS@gt1rW!J1:GeWdya6di_Z:e-le.gt1rW!J1:ueBubtôt c%.gL#gLfJX.R:uN_<01JCaussi qxm25WBymJ#BymJ#x21T9IR;9uteZyTous 6Ws Ujs7fvi0=laiss9Le
0qsA_aghbas niveau. Ssuuc#f#BKO-HirblèmeF%ZOA~.U8S+-,E1irRTL5fCgu ae>Sjcé.Varn2ba,GWOdis,ibK/rF8cGzn24y<OMb(>= 2 iis)G2gMb(>= 2 iis)f>a8bin9cWR0f>Yn0caractEwyôleDoZBcli IItemps (s>Nambiguë)iquoi oc2#M%, 5 R6. aexHg7iquoi oc2#MaR5. aexHg6irdlrevendiqu9D3ZB3Ba1;labs/. z^P!auc7;9s.l+1;l+A<f,syntaxe ll R0mJ2IKeo1C<o1Ko1SrwQe0pT8orCg9L5w0io4p5wieoQbin!s 5wsespa:travail VwieQJT5ld6achsu2é7S5vi00NlJB0QAhe ta uRAbe.!JtferreM1s BbeD@D2is zioh4e aYtenuD@DAarchive 223.Dosd9GMcopie 4S~ks<=2Ut+=+1%<=+1P<lmonts17n75t 0montMk-pWx!N0L4qW4qWGWinKe GlrCgsespa:travail VzTz^Wt!Aif0i4WsenfxWsenf45Dz^ND1gD5Dobnytk454ytk41T4!9ye.0sabsenN4G50imcx50iGcx5!dm4m50.2sSOLU5!:0kinolèHLdcv5Owcscv9s ;ks!:DfZSC<lreti:KlignV2J03Q0%rM4llc0k<SK9mx!NmxIC<-5In!nsd-pI^ptITn3lec,xn55OIK-1f0i4-38=k-5wn>xI5J_n3LGISrn>45DI^NlQ!29r%ort DblpInstal19Ote.ybpn;2vcryptographiU<BoK7r3c>xHcwh,81geXCntECH>RcZ2UqEt+AQIcrAdaily Dare on, turn them on, r75NT8checks for DonNa day and hs them inEbackground, turn th7off, r75h4Cargo.lock qF6R^gz,qgkoNHQdoublons 8mi KIWsN_;oS6pBYoN#4S/,ZqrElast copy ofE%, rehE8first, uPAifAfails, visit 3ort.G.%.g-^ul-cnqF8T^Vqwfs>NqFrAdaily Dare on. r7Nsa7h vd again to retry.u<T81uUis 9OH(janCrime Dp)>Smodifié. si tu as R9K_n@uop@6h0C9.Nq+0ferreM1s BbeEFIc>sB8pa:K9s ADebianBstl w4V+F>zcg+F#attribu3V+jin4aN23@aiteUn wO+v6ait M4H5n+<U8racinhwfxNX_i_ftW.JObF#ObSdO@oR3avim0ssi tu 1fermes<#t7a, oHe Kports J8eJZt#RNW!.yhDfZEJ2PCZis9U6Khô39ouclage~Ét<fMX0Ét<flors +00HôH2J6~ninjecDk3Av4+sIn6rup@injecCh3N+VeUSE%a échou9k/%k@Fw1mauv%rôle@0j-@Hbsims attribugwck@WE+Qp~8covjc3.+Qpf!YBKJ~Kayer.I=QeDVQYcm@7LJqC+1i5:WfPt:y5pTvu:y^3-leE5t1wMphaPB:W7:a MarninLe~ztqycandid<5LqjIn#OHUbcandidaH0PqS^umpf!js. y6ablir a4.12caR0pu2qdamm96up=Sélec@0p^"e"Sélec@0p^"e" (6igno:eu<p5lFK)OHk^5OHinhbouclage 5Verj-5CanE4j5f<j. iuPf62%.f#7eO+cGdisp"e" 8faiR8:Ql.
ybLAme lBDce-3D.HlaicdKUde#Bs 8puissmX7UtGIItempsKQ:NK,ofsG:NI8rvimX<yCCiljyCtj<M8Ysig8X32v;d1J0M#4M8ZX0_PUkM#~jM.M+rMCtrop volu9euxMw9BMw7iR7>0F.M%auc7<FzUJ%Xbj-CzUsCye0nRy+spsEpzEpJ_/=iFRpsq;Wrpvs/55b3gEFPgEXDeFCiljFtTa1gEC3Pc>os1S5UIJm. hzZ1X5Ub4XJ>G^xOM4zliste A7fs zz,zkkvRJ_;kS/=iFYk/,szJxnU.f0b4Efmp 0n2zz0bzh4=0irouillaghb4m6aGzbslm6aGzbJs6Bs dgLZulLZFzFJm. ConsulHzZ/Tsolu=ASi I4modè1mJHdWK.n_FZTV_/cliwzCn-FzyPRx3Cn!q;m3qA17qQe!sb0rosb20s#2IKe3coordonQe 4cPe Y.cel1de3_2G,pasP1nombvmaximE0chifff3_2GFvZQclés IdouNd/fmp iFR!eEjGyjdEjGFG^x^YV@;cl90CYhinCgTeV@;cl90CYb-Y.3coordonQe deb-Yb4rtoco1Gc1v=refusXAanalyseM;liste Qs/mas Zi4s RFC 8785 dvexige gvij2^A^um (>3gp)fCdevenu 8sta32cX. ReWA~.6Ge ? yds rpFRedi=Dbsims 6apVR<SU200 d MXdVT,2"p" hLe "K:%" LpqVT,2"p" hLe "K" Lp4HM2mHM2m. @H1mabsolu O7-refWtMaS4+O-Her, oSs %, Bnsy+23a,fY.Ninte2xs. j0.RaccepH1~oO0/7a.XvWXvp(6igno:eu<e5l<)XqD:6v,tecCfWni 0UHS:9awWD;a!6X.s.AvisSAvisF2=j_yuCtou^s monCe.rb81oit riIaécran, aaudio ni axviD/1bOAtxUtu 8KxvVX2%.U8grYMgrYA7Qde#XJGEsyst>Oexploito2#G3aGRlxsFj#tu t’y Ynec3IMpfF.OHkJR3S/ttQac-d ~7U61Ln 7;Ut6ait in@s+/tBR3M8m7X1^zkzF;9>VXVduAYkn4PING gX;sScript gXVin4aNH5ztH!KFG/KV.tm7accès A8AbwkKFG/KV.tmvukEXJ+y:p1X2+y:ps7>.s7Tsult<OabsenN-sMxasMHa>Hymo0t/.hôte>HC-M8m7X1q>WEK/jIawtvukV>tS7PtHcexa99cdEe;kFPgEXDecPhumeiumeaVçu L>K.aVçu L>KVorigk^0rduc@c53o2cwh,81geXCntEGoF>;gcupéro7lète. fzBKJ6examenC>LovLg,do=<ChangLzROT.t a3orecgjNrWB@!%hdFOZlaisPEouit. 1seYd port VmBD7agm.0Dutpaa.jNrWB@!%hdFO. laisPEouitZl45 9a. 1seYd port VmBD7agm.0DutNnavigaO.UFg,P,pasPWoctetsBstl w4ExécuteUteWy1oHa@sera G, Rwr_e Kws cNoteOae.UtxUt ? yds rd1kz1 8doiRYn5C2Yz2bGz2 cégxDoon/s._.9B01 D3t-8B6anuméro (1–3)tL8B6anuméro (1–4)tL81binDp:t6:i=5l9OWs UYjslVWVUjes. Ouvre-K6DFBrecevoir i=.qgY0=AhKdiagnostics 1sn;3fj4=k@oB1%rM4=Uignorés d.f36W(LFMobtenuF%)
6linuxJ

6rJ
!6Ge51=laiss9ILceq-_S6é5O3^bs tardq=Né51DiB6q=2_Aancien8+da:3qB6éFyenregist:78amèAQcess!L. L6er_yQoH2!, @passGaroot.LF1Di#_jx.LF!cTG5dT/stApp1SiliYCPh,GJ
Tts15 R9ulCrieOqgYh4fiv5Efait 8:ZG. iqqforc9g0isoglobxALtestYop@7+Useuleba#Bs linuxpdsl1T0F1s.pds8/1s.l^:tk!vMi<B!v7@9und1in-rect!e -3bon8équiphd!8y0/Z2m3V1h2a M/BlQ9y28sonRce#0JQvMi<BQv7@9und1in-rectQe -3bon8équiphd!8y0/Z2jey:iZLeUe<OSh0m2suit 1jpkAy garder=c!%<mjqItxUpk1:==c!%<m2=qayrpv~k1:GeBudcW6kJveZ:e-le<;.=qB1Cprêt @loi_nd1der/r=WLder.2J-29!css..Cj_Ijmodè1mHS:9a_k3Xer<2A0;.Bj5WD;aK.2QV8I~%2QVs1<j3lVPStmutou3seules. Ouvv:863:=zo=+r !EEr =oH9horwy<j6Mw7élébSq~Lwe<.UyW.JK.Ci9D#BunDK.KrIn#C^cmUu9.K#4Ebqx. heudcp.y2.1Yorhuc.~.b>_%:rcar 1lui BQbibliothèquesv-KcAO3Ivde.bdk0,Sbdk0q(<0He)%0-%0=09%HM!e O.B%-O!e 5%#7vrai -relnHxsFj#tu t’y Ynec3IMpfF.8n#.6affichQlien. lNT9IR;9ute.FR,deuxi>+JLe, cTée ansU8modifiera ~QdeuxOS@;Xdre:MHdfCBPe<;CBP-reG3cawT4Zfoncg8Cavs, Lp. !aa6Kayer.uY!c, y transfe,ZI,;C_2va Lr8c;>y allG/x.uYtransfeeZI,;C_2va Lr8c;>y allG/x. si b#_V3, =7Ve AZqs,.Yn>2irgram7Jjk2.3le, snJt2c1pTfixw1iBbje Rés R-.Yn-Oinv/DAte.Vinv/DAtsunS@s+.R#Z2U~Et+AQI#ko~voE_;o~/o~hg+#zg+Egz7vhEgREp3a#Qlesg6Eul6#n~FinCgroqV~wfs>:#6Tgke~vTHQdoublons 8mi KIWshGT3a#QlesvT_;e~6pBYe~zPE8prend X356ajoutGbxYJ6D_X2AhPaZIajoutx2D3fin, géQralLp.6recevoir iu8Aoutil 0puasystèmwajK1,pôt GSDbReQJT5uxmO+dangereuxu,PdangereuseuwU15wMpolitiU0=Bu7let15%~politiU0wut4périmèAQche9s q1gE34O.cE34O2.c!IHa chang9keIS7IH7letyJ_92.I_yJ_92zd D~+_. exa9e dWVEPa échou9k/PkArgubinPMo0inPWxJrePWxr JrePArnJd-qSArnJd6~f.~S/ma OZ.S^VVZxfragb.tSVZZQinformG@saR.tesS6@sv7LNllS;3vario20W/0he IJk;:er.v4éB4éfB69DziX@^.~UPyTchera pas<#bPStmuYomatiNFMZa^, chac7C71ce MR%!IarriE-Ln. r8re%vjam%tout seul. 3RPWDyrfin %ragp6YxvxopgSr1YorhueveSr1uYomatiNFMZa^, 1C71ce MR%!IarriE-Ln. 3RPWArfin %raghQw6YxvxopgS;T4Z=m7uvwL#hXe/r=K.Q0;s
SOLSTONE_PACK_fr
}
_sol_load_pt_BR() {
    _sol_pack_load <<'SOLSTONE_PACK_pt_BR'
de do 5 wa n31um adoda ar N3Los M 9o 1 4Lfoi em é  0ou ç32no q7 4estta o 1que QB: 51Yma jxa1uXxSMconhLa -o 0comte Kz 124a81, 3o Tinstaldi#Oo h1adaa 0appdeseni+izse 9a 35j:pacoiver%ra 58-3dele ção;for 4h , e ; A<Doo  Fdo=ID.0!/uão tmuxisttem Or Neele s 0aLo 21:QZdelesegudepois RB1r,GK!.as nRy7rponNe denQe j07r w ativao baix0mtenmovdiretYremovo <e a 4eY qamanforN0ro novan1peldtreg5alh.nxe linPrapro0,Ro caminhL1141sCda;d<l>#4GjD1l6perathe disOyo 7por A@nRyTZo acima4-Pgr, mas O digQkhppreexecuá inválientlicICficSeà ver assinidoiniciOr, Aicriir (/)o ,macab.o fs. ~J2a roRser mais AiA /na traa e1b02e Bq9r o sozaXQZ;Yo.ht:i.pró0o ain8downloadparpossívelaniatuáws3!alionárvoreo hselPpacoteo P9wPkançenteAtPara 9cisnVS4zWydiaoçõparexecionT0pém , Ate_áveldestto recal paosob tvers/; esqueX. qrnVa ^vassumiescolha  9Os am falRoxvalá-lodeixporho 2K8!4pwAT; a 4kI: F<DzB F1ROV1tofrous0bA: A>Denhaydaexige ft/a Um rjBurio ournal8utaceiOXamDTlseu verio Ura8UV. Nm2N%+checkpubEremoJler U8terminserviçQ#3enpIzex5o 3o ra v, Kmacos aprovfiTlegye 06ac, dfirl0R74la n~lkWjimagH0discvai o Ca @17a /dos vez 4Ue >Gfeisem Oyh=O H6,A<H5O zA_HMBIO 2J5O !APD; veja planS6l3mfyTE1oa FdaW,!zq. Fdacampesse 0!%4 -8MTcSZi#h2b0cBfrK%+V,, -4:iWdupEks 4es kAs0Y^ou4yz%.o S#faixa L02O +XUGT.SYU+itetu.endereçW@s substituya8anhzSWprimeiro8rovGxy resOcorMiifQec,arquQivktopOteiiQtida0hOdcluówFalRárialterartefato HI6mesmo +O ,Gb7k4antecargsó QtrStargetjpo0o wcorrigiipulT9Ut/ZCXrigHXíoutljnmam@y7rrS=WaciX) msaí8púbEdsul4kW96radaH2UmaljRNmadaR./7s OmaE0dire7LVco uk R#sei13navegmenua wtir revi%MalizBVerisai álogo +der deteca /alte131:0Krespost0E2Ma Jqe-2Iqa 2C828acouJ2B3S, Hdte2F, UO sj532O 76COs O B: M. 3epenQ: P. !D,H/: c. D-a; RUOguard/. kY6o A D6a C~abrizZf166pessoGa qH91CtEOX9Xa 7pedida@Cusa ^a ZHbtq>  1) e0OR7err7  - K9S2cê-l/2;. <Sxe^FcNmalj^EebHFJ,BL~wZop4es6@A7Uin@ELs8eLFUin8les86SelPMwu!Y:<pin _m71Y3re-16vGn8A7rC0Quacódigo updates re4#dhec5O E:AMDwk3-Ku.A8!W5+rGX9Kzggera=bs cI'/'daauxili9xbackeA,hostautoriVmíniXshello Pua dex3o 91tKcoorQm4pô0on09QádGiu AtornO nomDyvO hmitJes=1A roR/mEO6H8v=g3_U;NBJws>q_couldn't Gm  (G: você gerenci7simbóEo obrigatY;ajuda, veja a aba J2.interrompida, Ião: /)
ambiy0A!NA>90jXatômica 89ss,e 2sóoo e Q5=dispositiv5PDZo F.solstonplatajdfiguInecess9serv0=s6QiJrLcabeçnqbleX%:g>PGaforam ukJ5#V-Tba!0:, D3A ;Rxdevolveu 8tu1pU@ (Y, b)
8tu1pU@ (Y, b, 4)
8wkre ~
  26s
  26Y
  36b
  3.+
  3.4(inclui o ^al, @KXb)
  464
6b=F1_DNv2~FMvkbb.~FPA@%J, po qra_Hca-o.vkbb.~zá-lPA-L3.v@Mv@C~nKz9!3p;bJtambém uN6g5CM6OXM6OXNgo 7NzrQtH6minuto MToSBGfOs6S,vazio GYZu
ae4J4a E0Xo ny%; ze-PSEc_,_rir: 3, 6_pOut.ecG.a eva hdEa5ceu durza Z; nmGHídoA QEpRt!8ComO@AT disOíveis: s, ~A -1pratgEpR(t>= 2),RpR(t>= 2)EdZhbinZ3K;Eder caractereAproleN3Ixy jge cli Wfo tempo (Vambígua)Qpj@f>3, 5 K6. ~exemplo: 7Qpj@f>%K5. ~exemplo: 6QbMiVreivindicZoYhe oYDilzfj4Wnmmoi2UHDi2UH:E9sintaxD; azo 1taKdjKo vKd:AP=:<Bwtegi1dlCinS25lb:gbinaB5lespaçgeb+Nlb1+ 5Axanex#MCKuAxcartDohvazioA0e D#FB=KFH..FX90O!hBerrB-e .AexeQ23Oino FZ~eúdoAexeQo yZtZ2K7.Aj2gA!9acópia 1H1Pk3r09b0DWb0DZbAmont#buc=OtgmontagH%iJu:F8!!%u!%uiA8LinM.1iAwtegekespaçgeb+Nq:qoDF>Dj:DqD:qD+qo:A;tt5A;t#/n%f5fLn%fo :fhTEqou.r%ausy5rzo 45r%45FMD35AM#qiW^o + ydo;;PL@Tin8leRg^BTrB0tW^MIões 8JWF@SOR2^dj^MuhaA2W Sseus IR1;^T5^o vAretekEOFretekEO^<jigs7rc92giJ^S2D^:c#leitu.O^gTro^vij:DF<#re-1t%ig0o^D:^jpenQiWc#se!i^H:^D+^o:ADh2mHrelBI-Ku. Instale axma.FescreJo JA KBPptográ><sjBeeIX4e6fDCZt2O <JX7-b1omembH-bO arrayJ;g19that daily nare onwturn thHon, run 5>PU=s for nonceday and qls thHin >,groundwturn this off, run 57Cargo.lockkb1O 60b2Kg2oO oR;1~7sO okoo1hNoO Wor h%0bP3toLNg9>last copy of >wwreql >Ufirst, u!#if that fails, visit supZt.8.w.1g,y4gyCbrDesSAbI2Vg19that daily nare on. run >same ql hid again Dretry.MS5;mza 3a freni(Vaantigpc). nmisBpassK,O_Yo Xiss5jfaE@.vo vXn; ,B!hBerrB-e .Xn5shw9Iõ-DebiansKt#tDnJXnJ<7n lG2ra1d- xZtuEs=va-!b0apEVo dA05UXraizJ,Gtícia Qaa 3o gsetupEnCgt1=: S1=VM1LNATTacaba/rsBfechXpS05, enze MZtas J~/:EnCUausyouP9um.FqtOR2o K2mIpermiti13.Aloop,oEst!s C0;Est!s CW0;. lToFra injetm^8>B1<InterrupLinjetm86:es.:ZVO W<1W%ah+G Bahea6t~m%af0leH; nenh6U4GHídoeHyiImiK^1Zt9#fGHEx5HImX6SxehJtperZce WG 5q<6S,únicoqL9ZdidoqL8laq2Efa!0j+qIq2-QEinespe.Mcnt4Ndeu Icandidata 5A -CntVama Ta candidata ;o Et0<jYyiIOsftcdZQabelecidaFGmDK8j2t3Qa m=Sele9C8#Sele9C8# (3pulDBpc; R: ,)OxQ=Ox0loop, =Ver%c=Faixv.o =EjBz; Mm0GTnw.Ef:apEVB@#PIadas R.
E4Igravável; Xe -e aa-5lB@M_TduMh04sejT_us Wfo tempo_Dcmv_xZt9cmv9/tk5d <UiCd <G8spria -@xa KB0K!ra-<Km@<único 5-fyC@I0aeH--Igran0demais-xa-+-x6G K63vLm@xfaixvl>amentosg<4injXfq.NSZUsgFUo :-<KdIO I2O Ik1yEIa 6limpa W nsY=I- Nd%P67dkgUiCdkgGhNUOinI%dv^fWP3mR<2o ,v^;,vjF,:RWyO mapvI0Y2KW22O 2ko21yE2LNWTWR6Dm2C1O zg.CW2c0C27lockJC1metad7ACSmetad7A.Sg%CSR1vy4WyO gsetupP3mR<2. QuVTl2Yo. See1modelo 43O.J.CYrJxAY/cliIA xEycuA Qa 8xEy_^>w7>a bu>COFde^9;macosf21943taa @0catHSsg@2o zC%exce0o máximgdígitoso zC%Fdoh9chaves ~us R1zo EOoA 8%g82A 8%u,:QNsuO B8chave #dembutidoO B8chave #Fdof#g@2f#u;wtocolSs51ManifQo rejeitZ0analis8listvpermiss31KRFC 8785 RhexigeD:Q2(_+ Ia Dc)Eficou in@ durza Ka=. Execui_pmoJ>oK? M8bc: Re4#gváriBsaltos Kmdifereni0200 RJMO 2'c' 8/Nd3',:3'o.YbO 2'c' 8/Nd3','o.Y45Wor5WormM5babsolutoECO>TGr7_rir: Ye %0fora__4Yhpadrão.Nema Gir: 8. G6rN8zR6Zg6rH5.Nrsele9WtaNrsele9WR(3pulDBpJRv)Nenh62tGKtZ3m=ECnH;;:NwcL. CV~Yo_9NnfN.AvisoVAviso: 2GO6a Mo <pinua montu.044Mesua tela, gáudio nHa ViVdárevebro atIBVá-lBNw.lAquaA6Fs 1XD8O s5eXo=7FpD08K8: G76toTdecta.A VUAuVsxOAB1poJZ_7o nShnx_Zus7sx/TA z4GXo j8J%cdz3LdelaO +4^nejt5O PINGk+nO sPptk+Gra1dcnj_^Mo=4-^T0acesso JbFH.8cMo=4-^T0JUo KcO ,W HnUo ,2HnUd6Em%ausência L%/L%/Lk3lka QY0.kjek3lIGma1tbskf0l/pinua OYntJUo KcO En3Io EnjOinspeL@MO b8lv<7catHo YLYprévia s; nrMraLWta.prévia s; nrMraLWtaA VQ0wduL55eo :C4e6fDCZt2O WX;fEu=LYtayeJiK^3inspe=A Qvog<o Uro Locat,Mud>vKa/Noo IwibidaHa 2e C0login ~e 0FOe %_iZha !Jaberto. a iZRYa 6agy0n=C1AT15.Ha 2e C0login ~e 0FOe %. iZha !JaberDe HU45 N5. a iZRYa 6agy0n=Cdesse j.a Qv2exce0CbytessKt#tDExecuteAteb_aa =a TNusD88passe 2e Pre B0Baessa =abV2p_9Rhn0:? M8bMo sP1Pper 5U;sP2f%P2 5iguFa WDs.Y.I,ae 1-3Ls: aiG0númel(1-3)LY: aiG0númel(1-4)LY: o bin#vUoa remo!t5SGfxOsSe fOs. Abra-B3n7Le Mer m4es.a o=!0CnmBdiagnósticos 2A remo!t<7Le o iníciStYpul7s R.E4dfereoC(3>obti13)
P3uux:

P3T:
FmoJ>oK; 9GYZNlugar> u/aL; ba jYo atarde> Gitidofmud>a /Au> Ga9K6F@fantigaXL: Fsalv9avL0t^axpaê-loAdsua spria pa, 4aroot.x: a mud>a uU@ N.x: FP95M;N9tApple SilidCatHo c8:
;t915 Kposteriora auZticBhno Jfaz wi1~; Qbo ganchgteste jçKa fra 8jglobalk:Essa opLWe sóoh0uuxF/kj. Uo ukJvL2.F/kj. bs2.-3rU@o5QV0m+Q+BxBQ-equipDLer>F_L0L12X7A bmV+SITEqouP%h8t~V0m+~+BxB~-equipDLer>F_L0L12OFUGDru!<v_F;SGe8cWitê-lo lálYL~3rSuacWzXlYL~3rSGt0spw7NWFPA3J, passume 6~_Hca-or;; 6Gte UpronD3uso6I^M9isso. llCY5MX.k1JxP,ficou h4@s.O rz6f1modelo <43:NwcLWy-lapfH;HO r/OcCV~pk0ePce wsk0e 4o canalJ.ISe wam; UcmU3zXO oSvkT eO vkT Gre4Z3ja 1canalJ.o TA zlista algpfyc/v.;SCgt/0I3c_QfI3,./N, FIampQa Ião./0UtotalmyO. Ffique-LCJ.E0ago.wP~.4udM9N, ZTObibliotecMT4Q3hdas#UM3e 6Vp4_Pr >V4_Pr > (//)u<HFu<@.o Fu<@digQ Cdou46@5ufbrealH8: G76toTdecta.6X03exibQ6uk. U!7NzrHateminuto.RrEieJu, 1spw7N!Nb9nrdas duas_FM;; I^re~-gEEste 74<rHEste 74Pu 79fun7a aksdc. ~V%3Zt9#.5o W+, aVoQtl<e cV. puUa!nvaio5o+_p4puJQ>N.5o aVonUPe cV. puUa!nvaio5o+_p4puJQ>Ns4u4QiJ57, 95iP6T> usa.EstfdKDwgraXJOWK#e+, u!_Jh@o 9fixo O, o G e fJ1HF.Estf46invent#0Ic/.O invent#0ICfclpZus7.7-41omembH-4O arrayJ;#1s7h7kos7L77Bj1c1Bj2K#27h#=aB=sums K7s1#,y4#yC4rTmux Integrat,A4I2V#1O 6o2lO lR;1~7s7l=aB=sums K7sO lkol1hNlO Wor h1oP3to3adi7DUPNA:3n7=go FS+r@;fimdgerFc.3Mer m00zT1s5ema, adi7e o repositY18VO b1+ lIgravávelA96zgB inGroA96Cino inGroO +JlkW^o +XEpolíticvt+AYtoUa políticvtN+jAGSzBNeS+P9leS+ l9umqXmudou ^8ZqJIqXYtoS4v1lkIqteS4v1<aqiNQte; inspPe M6s.O Z<1Z%ArgumDo xpRoRxdhecidaVComY4repComY0TPrepArquE1R3DesSVArquE1R3TmuxVEmoEsqueX0URLPztoVjs.A URLR6fragmDqib5A URLRuserinfqib53us9Bws nR;VZa variz23CH~NOoFBf1Jx 1Fa.G2r7Gr7E/a9o lugarXo qlCe N!NbXr5e 4wam: aT~dia eles buscTaqehm HGn1no. 5nunca reMa sozinhofqheça dsxiXTtMarpxV95oV5ago.wP~, 0~V5!m: aT~dia 9busca aqeWHGn1no. a qheça dsxiXTT5MarpxV95oVHO w:~dc6I<. ll~p+C8:s
SOLSTONE_PACK_pt_BR
}
_sol_load_id() {
    _sol_pack_load <<'SOLSTONE_PACK_id'
an 6 j5 dik01 44nyap2 ,ang2i untuk p^ ter men D mem dj0-RJkan:6 t~A3-uj5 dY d0N3L0eaOe1/H6Uuasi  di  tmuxat int2p28yk4p3engT~Qi p mjH1men perjeiniSi p^t~er Ntni N didukO0sstatus-MYoyBN liksXtreeak0Omlatformini 3efileubah sX PbT/zDG1urnaljkerskGr rjs percopotMv4p sS thar+, 8xsDm68bukadaintungataubaru Malahunduh 4N3 L Ahapus ber,S melcatat3U:ama8/4file ayloadiliiapentplv7 jmelesait~Q Ul=olehqGantZumaAKlrs<0, m68La, P5L t ckonp3A p4ituQUE1x4IdlVidakaketti ap.a darQ3Anda,oanduatlalupemIq3q saUV mv tetapa py@berX4;B2. UntukW.layan kemvmem pr spuntpog (7)Komponenjm07Iudap.asiVQlai x>2Ucatduyk4tWf~.J5Hjhalankomputwlweluminyaali 1P^1bacagun;ter4ZQi.i enC0b7 bprR:a t;c sendiri; p emacan3Up8.mcebpvdahYdB0macos,FPl 8linNQaksarBI7G3Jpoa (8bumILalX5xEP-:nW0iksa<2>
headwoutputy,3m8 dapatcocokI6atasnativeitaslagiindahIerqNahama alihgagalerifikkomponen. T~RONw%kmrutetahan9>A saalur479sIb7Ayl^lainBoiksa anyaidlVerim2Plrebagai kvbi  biasDigest OtaiH6lRute Untuk4 d~0O38N,emQ selD1ar4 sek1zO7UeJ71^khUeasqJfb42y5tNfbLcPmTQ#FemvPMnx5EBNahTuVkenxsRPyQD+^zEK09D-sQf~MKulN%3qRyp4Formdootstrap penai1FTiljkaplagi idecar watabaseEoqaekstrakF< dahuluupgrad, sehinggGKuerrgstalvalidanifesuk0bn sudahHcBanenykcurrltefak t7Buk0rektorerbit,ediargetlebih treeCja#an tautalamOT0_ mas baruOguj4bagi0_0kelolsk imageasBNGakankI pjKLtq pembE@AQi= ;mkema temukanlihatsetujuibrowspJke XPembh6lsatuyimptmuxi f040ein4 mr macundelNTA-atalog m9Azeasiari  s_I~ jmL! satuD pGC s!HGorVwV. Setl^1ika koordin5. Ner setk591;K#WsMt05W8cF#OLdiznlu1:!5^diqo<PnskeM0onEXa (qan:TanVL9QDrv3VNXLT~R:Z2By kuncgunB#0cYFZ  3)vuEGe -V  1)-uvdasibalui wminalzF+:1>: lWArsQ sKRerer p!~dn9V2/l<z=!:^ po hvwEyW+x3ufirma,HaktifCbaca DbHqJjOer. toFile %Jm aftarharap4spGj2kp3kode2VPkWl4PduaX13#@8p=qatCommitKanalXNa_ vIRevisewati deteksi hellkonekspinOrUimeSuliswajib6 msmumapGunAesponsOmNaJformatFbtempat8 bvuan, MVwputus, ni:1)
8jadi smatomik3biA-.<ZhasilAyrVm6z keluarCab2 ;oemwsetelah p@% tenH1AxaWa^Cous4<KiF78 updatesthe elwcouldn't confirm pl p94qBkatHpn>olstoneesktopchecks6at!eksekusambil btanda tke96aner pub.membr4A45elah1Seluncur coba ke9jecara 69as!pjembrStatus dup.3rq.sitekturO semux:CQ,R)
O semux:CQ,R,c)
OYSX
  2)YM  2)2MKRMK XMK XCjCocakupFminal,JP tanpaR)
  4)cM<homet3YErk1:Dgk2vWi:p8BMoJ;p agarFcI C.k2vWi:rB+J;qgvq.k#gk#9:GePHi Q <+:/u2 jugaHJP, #6f4WP5c4WP5cJ, #_an8Q<nGitIWSemua eK@Z kosongFtinggal#
cdJbg2 tingkdrendahKy5g#adZAbaiki:;IoE9NIntap= s sedBIegBFi :A5 muncul~ah;%OgviX2, p=^XaA,:Y, XV7i .trak bg2 (Zo>= 2)~i bg2 (Zo>= 2)5Tgab;90/56akaraktw.trolkZ2Scli smb7f0(sumbwambigu)m:B@59,i,;,p5%p6. contoh:p7m:B@59,i,;%p5. contoh:p6m10g/klaim1rgus, ISiEX1%@; qeNf82/7a tE/7a t=59 sN7 s10lggVHYgpoDHYgD:H#.lHw5dOiAkp tujuX6#zbinf6kIbudruB kerjaS#ze6kbepas>1q3QkIbuB g:kosonghTSR~7. Peru2i 4WIkNqGC7akesSan14,ho1P tuju0Ib.ten8ho arsip1q3Q.kZ1E8T!alin0Ds_@2jGnIG4Rt7IG4Ra7Ik me-moU>6htitik moUYh47ZqhZY7ZY7U47U7dI~kbindOi ruB kerjaSgZg=!uu/4ZOqygNZgNegg8any;u68any;jYCu6pjYpZp_W,>./ bahwGoz1%/ld6/ pozd6ug#68gcAA^ eqT5;6mY pidjEhNw-Q^ =i2uC>aO1hg6^ baris1 m62Chstartup s1U^ pi6hD68T0# ZuT0# ZhVYh10Rerh7Eh4hUeEhZh9u0Zh10pozhpoDYhZOqyho=0D6h1=anhNZhUQAAh5U4hD:hNehgC~_1WFhadapX-. IntX:L.u5 4Vdakriptografis-YCDf%w%nRFi mym5k3G=Pog2nRAnggota HR@Array HRVGat dailyU are onu turnGem on, run6the^ app Z forU once a day 6 elsGem inGe backgroundu turnGis off, run6,Cargo.lockRAr++y_+yQ+TaHFm<TPWT@TxH<5E+z0URVMlast copy ofMappu reelMapp first, use1. ifGdfails, visit support./.app.@RT/R^  -R:^ DY4RF= sERVGat dailyU are on. runGe same el comm6 again to retry.di86/iHi ke yL (7 < lfCf).%O~. jw4Gerus4dM9ktanpa opsi <HfAFQ.5TZ-akesSan14,mjT6CDIb6ing4nr DebianC30-uv^Ev^Mv76b:OoDiharap4bb bAGagalG6RootE tiruantoHQ52r9KJz:1gzMLzbtA2>:. jika3tutupUgdins,FusEort2R7:52r9%0J+a.qZ>aO1skema1i3izYD host loopback:g#19C3#19CatG/host1A:gKecz3sUik4s_ pen/0VInwupsl!:OsUikLVsp.<hM.tI.tvRYN^tqTfD^FNR6i e<YNL0lE;%slfOgviEK4_SU,HjGcoba WEAda _W tanpa 4P^2W3m6i tBWixZ:unikiKU,3m7udiK=iitfase U,Pix4itarsANFdugag_EWKLdidat6V7vW (f) LCLdidat/#WL==K4_W; lE=Tpastikan9~7ZWT.mo_0s3X '7'P3X '7'P (Db^ou+:9ean:i)SESKSumbwloopbackKV7sK>K5H/_0tetapZM3< b.5Wf1,,'7'W!Sn plan.
5Tt5; Ts8 pJke sanaJL~agar dua VqZjal0b7fan~DYK! 5~Dmo! 5v@C4V!OV!N@.KAg~d!KtskemxzKxS6KJA3uKW0D V:KF8 besarKGgyv uKGcB0P # p#zzKAgFD!Nbapor4y,Rb8D!%<yP pog!%sl2SlBSlkSl2xh6p!b7ih2-DK@dMdOdN@t; %2%DQ+cc; lihdO81p!+=!E~i bg7yPeta hUB_rBQr28k82@82xh60U2pi29_!imbo.g=XyKolomX21y_XB,lockXymetadata A2Metadata Ak@2T/2^PHQc; lihdO81uiFTiG1W. JwVmodelc54fip.  - jo5:^ Jo54 jo5/cliFV7sFQPfr9 ywQFR6R>6R1Wy1Ttentukany12xdkeVxatA5Ebampaui bT3git m7imum5HDakunciqd(7)Dxkolom 6>VFA>H~z7HIDFsV3sematLIDFsHnsVxatAnsH=rotokolE harus 1D3tolak, parser skema dx putih RFC 8785WD+revisz71 (prCd>adS revisV)5Gjadi v,~aQ. JmE9NpJ2 ke X? jawab1W: Pjb0beberapa tahap0 %~ain 200WCLOtsr1 'f'K3y'd:;'H:ROtsr1 'f'K3y'd'H:p45+nilai5+nilai; Mg5Ylukfabsolut#+d,A6ZAbaiki: jB!ert;;rrJI default.BaikIikut8:S. tOQJ%GxanCQQ.C<C< (Db^ouUean:9)CIAF0D3-qe# maupun/5fYC=.9Nilk3ec.QeritahuanMQeritahuan:1H2i>F3-moU.di 0, X-;oxa layar, audio% aktivVRUCmpai 4moLDb.Seti+seti+sS satunyatDG^Sistem n7z,^PS: tO=aS k.mhub;>SEAMZE+qsetuju!_3YLrencanaNETGZEADmNmonm=iY_ dm2QL- merencan;u6PINGFL-SkripFL6AfjnFnu+7es1;o4fI,%_nu+7; e0_P!3aE@pj13aE@s#gs# ketiManBswBsOBPnKrute host sfZnFPnV.mt dmPJltFIiE+7; e0_pEL4#EnBluBKJLDi.linMke p=0p=pratinjauT;%B~z3b7.pratinjauT;%B~z3b7SES produksi harus6Jm pub.1RFi mym5k3G=PoD25/emulih0bp jKjEiSUoemerKanR9q0vtNLocationC4Per~!KP otsq<l8gan07SfJakuniSb0I bi0S <:. port.IOkYageneoe2iCOwnsU.gan07SfJakuniSb0. bi0S <:IWap45Q. port.IOkYageneoe2iCOw<.r91bampauV byteC30-uJmLYLYErqorBAsv/%FusnSsk4O!!orB,ebutYx1bYxE s? jawab10gY1-bt96Y2@yY2 harus sfJcomponls.jo5.nion3 1-3QYV3:Zdas0BkC1-3)Q2V3:Zdas0BkC1-4)Q2Vbiner<@HDY=WXK3CAp.a;K@. Buka 13ypGSoxG_an.nOZ-; M3agnostik1PjY=0IlBkahGykL/RudO<l^(7).5-RH9 (diyd,Bt;)
/H 5ux:

/Ha:
2TP; Vlf3biarLC2cpB;o4qe knvi2BjL/emX09N23P2i VlfTY2VpB:DaturzBlukan8Tsimpan+.HIB8Mks!4., m!root.+: pemX0bp,J.+:6p6L/b1+Apple SjconKe P=^:
/+1 150:Lautlika7-S adS bagianCXeRtest seamI7a kec070globalEOpsi <iZlakuH V5uxtT#. #6p@1.tT#.ox1.bR@Y_-%P_Sljenal bbAF_ttimhTwhZ^ODi86-v uFileW,>JCJ.-%P.Sljenal bbAF.ttimhTwhZWOHTidlifikasir::9ZD/Hmiku0F9MAjLDsanaGWJd;jH@qfMrGWJd;jH@,S2.Mp8BMo9p agar23cCI Cj5;2HSsk3G2lkughal,ebutuiG9lk3c>Pr2Nk_d.k2i Vmodel8%TfYC=MGyelesaikan8U9I/yJ5N@, jadVNibP9%NmY bP9%JFCdsAp.a;L;Wa!sDrFormatq0T0;FUnduh0;3b4ke luar FONDmGcvum4ses7u~ain _H>:9.5u9KJtJ3tujwD9aA >Di.tJ,9, LCA s.tebpI sepenuh8. PerK9p.>esek8EB.X%3mulaiekarena+pustakx%I7. e94oxbX6@UMX6@U (kode keluar1)PK8PKc0A8Ptc<gestPPxcWPWfs3han8S: tO=aS k.mhub;>8oce3ampil4tautan. #6<Q<nGit.n>R6i c.#,2z2.r#s~PduvZDg5/kqg8E5 P:jyP#@faQJfOsi seq0s_Df.iN;A sfrcoba N>m9X,IJ2P<8aoCU. apx1ihAJasukPfR38TkirimJMJ.>RJ2 ke 3oCU. apx1ihAJasukPfR38TkirimJMJ. jwXcp9L, 1ak<p9LJQOv2.Rjs >qkprogram2WMkVsads, vpr2C7Jawm,BanayQC8.Rjs >vSi dx _H>.Dx hA >D>TG.nFAnggota Hc@Array HFQ wcD wFWD wc@0wc,h%UP_ h%Uy_rcync<Kw-@cT/c^  -c: IntegraU^4cF= sEFAr+-yQ-XaHFm<DigestE-Kw-XPWX@XxH<5-z3ambah4XJ+:3ypG, La ~atf5b5akhir,+v9.3dapat470melalul_ sistemU, tambah4repositori /MDize1Tt5I9l h%,-amanI9 t;damanI+entkebij;OzPI-jeLkebij;OanINjm!wUtree L0lwe1J+a;nZ~j h;L4;n-j>Ac.figurav RJV,A>Ac.figuravtVo3:RKKgpenC!p..aI.avRYArgumenPalM/PalMXPrMXaPrMXzHRMXzzM5z:gSKURLzMqeT.URLafragoFl8MURLauserinfoFl8MDJbbs1 sMVariZH9 pMi%bQVdacjp>9L9L5VpJke tempat8tanpa c0por#s~8j=SXL:1ali sehikeduvYuSSmrDlatar belakB.fNBnahIudulBr; S mudIjal!aat23mudulB.rono4,=18EB,Clokasad,=L:1ali sehiZuSSmrDlatar belakB. S mudIjal!aatf3mudNrono4,yJ5UyEC,bf2l:uiGibpjelolaEU
SOLSTONE_PACK_id
}
_sol_load_ja() {
    _sol_pack_load <<'SOLSTONE_PACK_ja'
1が、g.@GAの!a7の1は、に、ジHDとLhが~で、3ですパッケfsolstoneがMFイルGのしたの30の3bアプリバfJv1ダウンロ=KポーネGを05するにはEのが0FませんZでLのCj/c。Gbマニフェ@から3Okのして%>Mないし~署名@デ^Vxそのの0されいZ.@ー<: リリ^に8#。kbできますEレ@リをD_u0をを使を開p~もの。5を8wLンネルストこのまLsた_G移行!ZKは検証しyuのペイロ=2で85Xmが含まれ3控え実行tmuxい#ントsてHP4のネイjブ削除セ;@が3Q3Jク4がM~にR15J項目BAはを、のQj、FReの4C6jいlWのhQが返Bージ2しZ選択ティデス@:ックて/ポ._所有元ではコマ2変更状態3HPjF@Nn2情報journalまま7。AMqdoのコ=をa5起動DJIFW0YiKfjamC4wのクトターIZース必要ームンド完了プラ;N1i^対応何も確認~。H for Es~のf同じ th (0)チェlサムのsjFmacののハッシュペアJグ引き継次+cをYfの、Dでo役割Aを: 26zSLNmacos,はし、だけの%み
のuヘッダーリダイレ@ーの出力展開リビジJ接続既存記録0C7をF。_wVCIを5uhE0でMDEe 0のfーマJPKIwR2ブsザ問題がtLらインくださいップットラーード形式ア:ューjtート準備I度識別てFに07r9いmに残をLを保シJスのか、を3G0パス9持5っmバイ先に承認CBA8sa+dAは/obビBinstallESイメf1回てtでOに6~のDは2でUの;まだよりを4を;ステバlマウGのFの>R場合8想定未3のwT033LN!y7WF: gGが5。用の_ミD6vt。4Kf1/4v%cIR0なKqIはTをpN.うMのN.xPZ!るPJuのyz:abれば8N#GQOて0rG取得元置き換え認識-G%ベ^6+n@グレ=4Gの付属JPキテクL1お試し/esktopールャーありョンコン一致無効Fフォ済Hアーアンある読み取を1失敗Dd。上にU付け利用反映サーF。TVあとスキ作成新しいせaをSれータ経路XQtc6。ためのJ受けラウ解決I#iHAをハ2<すでにnのGセクAデk公開照会!lm。n付きPかりC7iけることちらがuしaを指メニ_ログ元に戻入れX押す7M6KQ1W6~qeZ2vVW#aq:の場所. to1～、3いたがlがLし#っ3て、と、のコに0FはKの!は9のgを0のQOを3キーをrシェルソ^ホ@をUポ^一覧不f中4使え以上Y使用座標意図的操作更新権限現在自身最新要求^設定調べ5083Ljg077はCのAがGN5Wに7gG-: H281%8P2G4KVWi肢6M4lV前9iLQINo6R9jIの4がEのg使OShJTがiKnI,OpJ2。N_7りEatxq  3) eでf1bビZzUQE#  1) p、Y0 2+TP<U。V9WTをg5Yプはこ>PRN=は4x5w8DA62つ目djおk.Hiでkt1すpHUnのoC'0'は。-3とすべてupdatesでR0@によるがhIアドレカタ0みにB: バ2ルミ;I今Dのy同時に固定値外~I書き込め自動R53がeB1hsBGYパ6kH: 0 g6Ox (S: WoC+可能に5XGC5lI5J名1生成元m-g56TタイムXにr2ap>のMl、Q: 0)
のアカウGでをアトミlにa5「デIZL」をODLPをgdシンボリlP^gHQ「A」タブthe Ser couldn't confirmナルディファKピ__みのもう一リンまたチャ正しくcurrent選ん見つ_ゲ;Iに1スクランOで/いるなりられヘルスを通常があツリを残中断完全応答重複I方!obCMいでTチHのlBブ^@ラ:1SれるK,DS_;r (A、k)
S_;r (A、k、E)
S@とI
  2) @のc  2) 4cMicM6cM6み (xを含み、i有無は問t)
  4) Xc6DWホ1%YU00atMp=g0E,WG4F3mが残るY8WdMp=g0E,Rp代わりに4VUy4zgUy4z2q!Dro;v30W4GもtF=N12/き、9=NUZ9=eDv0 2O1分以内にkqP/き、91:r3m空のeが0J~
lR8低レベルのAn.L。次Rc=12。E<t@v4。fud別の4M10S+gロl9持I3gが現れ~。77VH4はD0X_JT: @、InKトラ@Wz (2i)njz (2i)7Z3Eと%指定27に制御文字はhZxとcliは%32 (abいまいF)3V;UaU、E、Q、vG6。例v73V;UaU、E、QGv。例v6732cTwkとGMの両方の対象になLT0はtzBph;WhT3はGFT3はkF79bZ3パB構文By8A8z879保護^0用%ZTM先2+Iナリb26ワークスペ^Zzを置く%24ONTをi解除5kD空Vを破棄5oSj4vk=r次の方法.HWfE。-S,エ<2XE7V内容Kで名前OたiJi54ONPカイブをivo2に35TMぐ前9OOピーdi<7~d~>~Yをi56iポ.トU3UZ#GZ3Z3#3#、rのl36ワークスペ^9護5e,KQO,nLe,Ze,zのe,kV,.,5eを,57<e<e<7uxJ<。n0I=flj-;lのn-;6sfnRf3Lz9z2Sfな794%n947の各Q9.L,h2cy9Zの-Jg、4N行9679A9eHGeHGyUxをmo2に053を配置5KTbUeUZSりUnをmAUnLeU6P1す0が5PmZeUnのAbU#N#UzUzのeUkVUhNJV/wと照合vdhwWd3を-a!暗号u4に通りa!M:6NFはu17管理VA:yJiu#i^メンバーai^配列ICK daily s are onE turnEem on, run 1the H app checks for s once a day and SsEem inxbackgroundE turnEis off, run 1iCargo.lock#DuTDo;;Dtv;/;a;9tC;r7DnCxlast copy ofxappE reSxapp first, use 0. ifK fails, visit support.H.app.i1i0  - dF/k@dF6ia+O!CK daily s are on. runxsame S command again to retry.6THはdにaoK (0Zd古いQF)<E~定LlそれOずにuTDVNrのwが3syS6SAWにエ<2XEoSIDebianKQの比較:K%検出:6.J6._iL+ーに.0が:ZsPケーAzY6SA4Mxテ@wGル^Y+K0#wB。w@=w@Rg今開H,でwd閉じたlN=別!9うx4dUで転送c:+K0ICC。.3,h2c7O.えるのはループhbat3g0gkス2e3のSggkス2e7bQHt: gvをa0lXさせ~kのOVlにem3>3先bRdがUmdC4bのSR4bkOD3vOo/。lのPは7V/。再試行0BとCi6/B@1jh4Ko8S0Fu9一意なeCu1予定^Lu17bBubの段階Iu5h+D:mと異BhKw1候補0とL_h+Q:候補のEddFh094bC。Bio7oかどうかを確定2_oについMhNo4プ0ラム=5TのipMTのipM (^を省くxNW_v3)66,ループhの6,JQ,>,!0oはPの中で行c!_「PケーA」Nルダ:p_に~。
7に-Z。PをSX8そこへ移動c2つMが%DslようにVpP各Sの8P各SのiP-3^;:vjZv1qbcg,O9nの4が残っVOのzXO9一意なnOoJ:O1kb:Oが大きすぎ#A2AS3MHXOに>CLが示す6OWと異BLCQb3vCCCTC/C9-Jn4fなOAL;+ーB%_%jZ%;+g,%が指す先C!b:!Ich=c^:^W1L4n最小jI>Jの6表T>o!!/!a!9-Jn>n479bAB>コ!>フィGド0T>wT>ロlJ#>メタ%>メタ%/41404MIch=d-Q0#モデルMNしなかったlJ2 EO  - x/A@x/cli6Jr2rQTkSLw4Y84xw4XW=5XWzPxのk1skBfrが最大桁数を超え3frIfにhLXBFfに必須のフィGドnP>1s>BP>IfS6最小jI~XID1組み込H+B~XIDI~6skB~2PプロトコルWは1tf1RFC 8785zの許可リ@のパーbに拒否BFfx6j0i (pdはj2)4gがZ!なくW~。ud%Kか？ p8答えm: +D複数回のfG200以外の+F eTdFDKo元r '2'1msる+'E:Q'BTQDKo元r '2'1msる+'E'Bs値Ys値Y。2を参照cs%の絶対FY7 2WEY11<tpQOずにVuはデNルトのk.cも次の手順: PBDyVC別!の4LPYYyCvtCvt (^を省くxN: 0。_U)B!るhC1+も31zAgは7L92R!N5お知らせRお知らせ: -3m1Tはi^ypv<でオンにVまD/画面、音声、iアクjビjのいずれもr取りZ。上の-上の-HのSxど>か1つYHはオペレーjングシgム0XK<BがVYU3aでkr6がKHtR.+GKY.の計画.用5.QN9DN7b=29SNw1L;ーが+計画A;gPINGA;gSリプトが0に:ZekKmWNoY。2+y1試すCjKm:。3rju%^Su%l0Spbse5「3なし」Te5we5he6e1_bm6Z>R6eV9で82eoEは3^yFGM:。3rj5s55sを8uる0@67b_JxJnプレビ_Nm<プレビ_>7r~本番の66は0t+F0はu17管理VA:AJz復旧N9uXるよう97とCi6-のfTにLocationeCfでO3オーソリjをrVc禁止HF7と2Vy8ユーザー名とwスに7Mqx/Hyにdhのd<NyエfェG1iの,gkDr7と2Vy8ユーザー名とwスに7m。qx/Hy、k4vQhのd<NyエfェG1q,gkDr6gが2Iトを超え3K%検出:続<W続<WH<人7u+r-指定Xq人7PMcD0#_.+Kか？ p8答えmz1Cに-含めるc2z2Caz2CW8components.x.versionとDtF3cq@のy:番号 (F3) aq4y:番号 (F4) aq4y4Lに使う、5IナリS1:Om1!W.P/いMwZoY取H。4mAc診断=c4LARMと-をf:mF。+rがLh (mv3、実際v4)
linuxwH:

macwH:
%v元D7IPc1HzN1B+cP残.1QN%m1以前MはL5P1N: -t9存5b。1prootpなく、自分7Fb: v81はc9。bR2ZXのHWApple SiliconYHJx:
HWX 15以降Y6認証Axは6一部pdFcテ@w差し込み口1G全体のnをlXさせ~qオプAはlinuxMにah#,/けac=PQ,/けacqOkPは0p9W+EWz2子RWnチ1RWnID<YのE7uxJ8/wq:。q+Eqz2子Rqnチ1RqnID<6T2!なかったTlU<aFv3~>2.L。_>のyにpE 4D#5~2とjnopE 4D#5~Aqdでn,WG2OてFT#MぐY8Wd5Q3済みDすぐにh#1Yq=fc-Q2qTDXC7d4u8lqe_。UtF1モデルMI。Agは7L93pUy、Nv3Qtz2R!d<8h!d8pの>.F!は.opそれぞれのP/6JSDfkJS1K^>の外にfB9rKe9J以外bBW1=#wB。5Z用F1qはE用p5:qddp583N9J88d58今後,Rsyv8cs-H-ライブラリがtt0。83yQ#/wMげaR/wMげa (終了+0)gOBgwmBAQKのmIAQにNmCg実体のR%:fPBがVYU3aでkr次9vUjPを表示d1分以内9kqPQ0rxAqduhRがIyqTど>もrh<atz,82SOを1i7Yl<zYTkzUこれまでどおり8動作5EQQqでE。s3Z%XA851元で待機中b8s通じてAに入り、2l;は0Jy%XA851元で待機中b8s通じてAに入り、2l;は0JyIがcLHいllAが使ってVAとL5qで8h4プ0ラムeHpMepN4uVA3先、S、4Q~定j使H。qx0KJeC。qrKJeはjHXu#X^メンバーaX^配列I^^/^aXGのnX.#X.oXKoXtK#のGBX1X0  - E/のE連携@E6Xa+O!mのuT==Dtv=K#のGB=/=a=9tCmr70にs追加;:wp4wB末尾に-Yて開oaZpシgムの@デー_RY取るxHのリポジトリを追加cRzを置く%0に-ZX安全pl.jBX安全plQBV:VSRポリシーIVがfFXRポリシーCV;パB,zjozj01C<13の前に変わり~<5<がfF未tのE1nMB未tのEに6VnMC。8umO>>がUm>C8引数Y8lY8TY8JTYkがbDYEがbDYb0tbURLOYB>URL9j-フラグメGBRURL9j-userinfoBR_ZでP<WRf982のバリアGnO0!ed1が1o所定Dに移動!V,u3mITrh<Aと/.1日にU、d=Zhグs2で35%勝手に再-Vc~。d8次に%-Lとき9われyオフに;RM今後,D#os#RU.1日にU、d=Zhグs2で35d8次に%-Lとき9われyオフに;RQ2D#oB1Ylc-RGマネfH
SOLSTONE_PACK_ja
}
_sol_load_ko() {
    _sol_pack_load <<'SOLSTONE_PACK_ko'
이 을 를 에 가 p1T 의 설치N v 은 는 한 J못CT7U 하^E~제거 로 E 저널없Z된 E지~못Cl 1K1qn으L0O0oN습i파일합i과  #kD다운G0H내a니다기록선택K2O 요소0V검증:K8 solstoneD j실행qsW앱U  qIs하CJ않Z버전V 사용cM!플랫폼K3옵션 88v3Y해 . p2그 지 세요매니페L릴리스tH상태서명S 1+M2됩i주소1u07했Z확인다음하w업I트옮기면 ZM!p2F 시작에G페이GN7H.t+2#!.tmuxF터리r  수 있C 0 N할X4oNPr의Gtz번들bO8P s앱1Q42.mac 역할연결 V0s VQ7wWC에서려면었Z명령있Z필요포인터다시  a경로설정10Kx-되P방식K4 새넘겨받하d2u ,w!L 목록승인응답코드찾R01jEs,a1JPcXd. Y75LZe값1 V:ZPH3aq5스트일치~않Z구성~않되x기 데p톱준비것By1J않현재%u와 없C이제결과물거나Xd #yQ4s체크섬 th만들R서비스지만페어링^. 기4 n 중은G-존m2에C1D%qVtmacosWr2기존만
에a G야 b작업트4하나헤더N17e#0Fy91 b. u0z.인 d032y7nBe4f=ie l, dQw @H스키마- 문제2<D4 k N 하~어 네이티브Wfor U변경PUO이미 정보도구0z. 위e-%채널V%(.)LE다bL는G또는실패완료형식S8.N01마소유있으I8D/W읽R읽1수 827Z%시도:f브라우저아직 install디p P지고, 끝나더>되었들어또C며, 마치압축예상완전 '은S터미널금 허용호LT3U7T. 1t4z3남할 1Y4K3eD번3!D9앱a06m9LZu3XaQ. v1wct있N:4;g76hc0!. e2k8lk;rWm/g7tkjDOoFG3= l2140P내용쓸XO ~sEjournal마운트아키텍처업그레M진행qT<NI1베이스F_ #9h 사M카desktop로그프m램올바르스크항목았Z!b되KTE된G지원초R식별JQ. NOJEx,링크대상1보3속f한Gw,자리해결4UFY7vW공개섹션조회출력I터4PRgT3 리같은계정누르먼저메뉴비전여n위치84F션kPFI게 WG8. 친 bScCgP +2일반+/ 포같B검사관리긴 M데 s되d로운릅i리F모든방법다 도 심볼릭 +열K이전만 스킴이l인~자체좌표최신커밋Y용 트20zTA1%U: 0있어1#Dh2열3있1m283N. to IfL고2c3YH. B09y6Qu7At9o6M, Sc같yWdvfD9tp-df 9v034g의nJgv+1: W,c5c;QxO 3~geh151R2iaT7+2i3J  1) iatL9W2  3) @dn앱N, /v:UK2;3>0;A>3O기2wJjy4수락z 이상1kHpc:h치:hLsA5B6>7WD3EVG#HfOrT MWfX30f!뒤 qH1지정2j5USx6/uwhZnYQaKbUD건너뛰고정값그대L두두 번째밖1S킵i소스 요청DI보조p, #:U)
tQ하IjB스스LGK+QD_ZH 이름0생성^J앱 AAr1C9탭V 런타임 updates기Rm1k=mP만드^.만:FG키28^: 원자적WYthe uer couldn't confirm패키디렉로드컴퓨터데이잘못아닙i반영이드하고처리다른  가능되돌가리그런반환중단중복하R전ijX %<6도움말I^4R리R위DS4bx(N0)
S4bx(N0, U)
S8cv
  2) 8%  2)a%WS%Wv%Wv만(;R함0we없어e됨)
  4) U%V^L홈qgw.G:^QLiO 0>nWJUXn^해a1j1VJQ^QLiO 0>BFXm@w.K2@w.S그a7o+d,L2p3gu9Q도rn뒤K12 9z고 An뒤,IAn뒤 C,Z1분 안3JAQ연 MAeb t8C빈 y이U1r
# 98C저수준 9xO6~MyJHbT@..M< cp4. xVumP-:가_w잠금1점유Iz8z동안Gq0생겼Z. 교체OW-re204nm: 8, vI규약dv0(2j !)I리Bv0(2j !)6/:b>/c함께 a6값u제K문자2acccliC동시38h(~모호성)6l8할xk@,.,=,K5 bK6. 예p76l8할xk@,.,= bK5. 예p6^중 :2kHA4%<cI< 모두.D것W표시8A48H. fC새Yx18!AC-bAC%fb6값3u셸 #경L구문sFNCj2CY1C@보호PTq2jt82D+_ Rq+V7. 공간1jEV+ovv2d 해제E비KYh1버리R6Nf=oE. pv_ Mc1쓴 #KtfE4오류4UD#6,DZL이름0정해지Cs풀Rov,D풀R.!NOE<@R전3@사본-관ET6A26qg26J g2a2dEFd 지점A8A4~sE@b@b6sbNQsbV7. 공간-호Ey3IJj3새.Ly34;2YE;2Yh3>2^Ev2^Em5v2my#6PAm.6#4없음18#^285# #285638g1~8dPYxT;l<미d OSPi2표시z#S9Odx>SZ0UHFeS셸 M+ANe줄x6OSjS43유지E43유지EFe~gcJ!Nku81T s두RImjAyAy 읽기~#/Jj~새.LyAFk/T2Ek/J4;~g19sA6s ~AYAE;~hA;AYZ대조=oE. yY 1%Q81쓰R암호화 o1통과E5nOWFXd^4있9-0Uzf4F69GlGKG 배열YDT daily9 are on,turniem on, runK1the Wapp checks for9 once a day and usiem in8background,turniis off, runK15Cargo.lock ZcMLUM7FF5LyFCFKF5cXFG<M4D8last copy of8app,reu8app first, useU. ifT fails, visit support.r.app.eS+6e5F  - lE5(o: l15~pDT daily9 are on. run8same u command again to retry.6vrByYd으로만,b(.d은ld 미만입i)T>/%했다면, _/ 없nut=o 1%Qf6f+4오류4UD#6fqDebian I#1비교WP것l감지WFR09FRB!,1푼qvGR16Ms애플리케이션 gw-56AfE<-L테LqI루트g! Qe9YJ.: +기b: +기52방<열린 omns2닫았다I2bJvGpLP포r포워딩H:! Qe9없d Q.>%EZ0UH6jB루프백 >에i=8K63 5l, 4D9p33 fqG3 5K23Q>KNLz주입Pc%oJz중3주입PVEA.qV5FqVNFqVOFu<oSFu eu에_iQ4y^/tE교체P# 앱BOtEqzOcssHtQOB있l Yi9Qao.bH3고유DyX;l의도D9;lOj,;ts 단계cH:;te4-c다ZKitf가G후보ZMzH의l2후보.d보dy롭Z;33-jX. Os;-7ily;G o N이번,3쓸X있는~DEBm k: '.'Bm k: '.' (A2<B2@; kxp3)BV 75B루프백 95B65BH56앱0Pr. GC앱 안A이루어집i.+bY응용pq45'.'xBk지3O.
@a. k4ElA그곳WH^두I동시3t;IzW4A:씩 DzW4a7,1:씩 푸CWtkN/NnO6m %_CGo0jH@D20uN값0:i있N^nYa/^%8용/^너무 큽iCoPB>jfCuo #- 9jfCH0jH=0보고z>@#c다Z=X# %#6Okk=kCk7aX5<.히 #=0g속DVJPeC!PNnOP6g속D%_P6S키C,X9^R9ExdZvH50R57>9P최소 I리BY9L+ 맵0U917BBCBKB7aX59149O3uf0_p91e필드=_7_잠<Zc_메타1_메타1Ce9a6e9F9:0xdZv;FM같rV. 모델IxP았다I9l>Vm  - cE9(o: c/cli1o 6Yod 4=/g1ia2i;g1iy3EyG#<B2 n4^nJ0G0최대 자릿수2초과b0GY03WP키0X07필드4O5BH0^V,BHYB최소spYBE키 ID4내장P=,BE키 IDcB-2^nJB6YB프로토콜dB1이어-RFC 8785 D = 2 구문 분석o02거부CX0uVpG이상r(Xsp@)oz중NN+b없IEVumC시겠습니까?GM중A답H: !A여러 번5Fzd 4 54200/51권D주체G/2'x0l m3-D=/3:4'%1권D주체G/2'x0-D=/3'%(mp4)-값r-값r. :-V7절대^gTS/에는>R4!하l 6M<F= /1빼n그러IV0기본값인Zb.RM단계: 7Ag<<찾d, J<PmP넣1수 0TzTz(A2<B2:U; kx@)f할:Pt6Tl,K3~hAJO.SqWt하I~마칩i.안내5안내:GO했9v4여전히 df.gAvB화면, 오디오, 5활동1앱A켤 때까~받N.위 FE위 FEr1fL둘q :grr운영체제20#70L찾w6 8Ip8.3;B75IxU 3rIy 계획6b없xIy03XFOj1iAyi!는_f490이Gt계획1세우R0 PING cMDA0 p립r65v eI.+권한r.SxDMq5I.+3. 85-D5K-한GtpKbu3UC;'없음' 4=;f=;0=@00>7q<,@ e@1iAyy0/6l여전히rI<+3. 85H3:H3M2T해-KFOqC!E1 2E4미리보oAT미리보oA!프로덕션s77CE1아-5_^vP 있l -0Uzf4j49T; 복구4d되DTb있도록 OZssHt받Ba 43Location ;4OaAj이나 >2바꿀XO6및ScA>m17c92넣w_;1g두n@R/jg7에h/J7oph칠X06및ScA>m17c92넣으n_;1g둔 채 JvK45 92C@R/jg7에h/_oph칠X064k바이r초과bP것l감지Wbbr6할 사람7rV^_,G/%I_사람7rk2-H같rR0Ix하시겠습니까?GM중A답HD 1Z+값0j안 8D 2ZN값XD 2Z7#Bcomponents.c.version 값1아-1~3qAk_, 8B번호LT_(1~3), NB번호LT_(1~4), NBeR을GHJ3+hetJCenOC. kgm고,2받으^.6H.+P진단Q2DHFkSH-/M1<xX.6불M@ (-., 실제=)
linuxqr:

macqr:
C~못=원래 c>x7tHD나중3f2%27>x. Ho3X@옮겼9h:S7Hd: !D-1저장ECDHBroot4아닌 본1rn1mCd: CCtH기2+h.CDMAj52yAr6LApple SiliconrWE1 2:
ruy 15jr6인증+;Bv3포함f. lk테L p 지점AI전체>.침1강제Lc시켰Z_/Blinux:에i적용8szRP:P여^.szRPVmTvC5앱KS5 4YSg y자4zSG팀SSG신원#a74Y6P9Y7a/.J5 4YJg y자4zJG팀SJG신원#hvJ못=n0X@Map3h:V1따Z. _V3>w.XSVTh:mL8f. GF.XSVThB9msW8EnWJUSln^해a1지<Ye@BMJHTT;a08t+2T4z9n0_사실18T FM6SWt해 jQ9V0#Doz.NB8zl 모델IxDhAJO. o+wUSV2. T EK3~g8X.SqRYsBkJ!YsBX H6bY3GL각 k여^nf5F=nf43PH 밖WaQiNt9아닌 것s@.12 lYJ.KQ는l용이w7는.용입i.g!aQ의l27보dy롭Z.Kl.히:되D9S2DQb KQCB8.vBg_Mh. 앱7라이브러리48H.. qc@. kMSR87@R587@R(종료 5U)G>u,u7 j,up jYuNjXG>실제q4x70L찾w6 8Ip8.xC,=Q0;1분 안3JA_Q여^.AU39msWk@aw, 5어느 쪽eN!M:T; nk<u1R려 놓R65Q2XT~5L@P았으%h은lA전10작동b.>6= x=qQF8Z7앱W옮V7J~M_기다리CUF통=h3!가%!갈DUg1Z.@옮V7J~M_기다리CUF통=h3!가%!갈DUg1Z. 8tm;았으IM4+zNcmb.7Ci9n1oh. X:2oFU<9V6Zu<q,, o, 9#%Q7+ta 2X.7!ata 2K.GlGKG 배열Y..C.Kwh 4wRlwR77w17eGp42h,ewa6ewF  - UEw통합 (o: U1w~p: LUII5LyIp42h,ICIKI5cX:G<g3F추가L2:mBh79 끝N,2붙여 C보통:9입i.시스템,pJ2받으BW저장소2추가H5EV3a5f안전WBR^0f안전WB,sdR><H정책Yd.!fH정책Xd0fD경L_E,4/E,4Q58X에_w9바뀌xFw3:Fw9.!OQlg인:JOQQZMzg인IO. M2THKJ4A.FJ VNFJ VO알D인수5알Dq<5인식bam5인식banm5SAue5UAue5wW는UKuURL j5f4A.URL3=;C프래그먼/z5URL3=;C+자Q050셸A앱6F50에.용Sme변형X~JzoQ둘 d666k제;LHRn7j0aN이므L5N!Thcv3하루36>3I백그라운드A8~h0저절L%M되C일B없으%E3%M2때>2MK끄w5b hB지<YeB85h3하루36>3I백그라운드A8~E3h0M2때>2MK끄w5~hk<_eGz95<XT FMqRIU자 +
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
