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
de el la El no se o 01ar que g wa Pe d1un L _5es en  0al conó La 45h estci=os su : 7a 2a 0810A2y1 entvRDx40las 72o DadalSD:des 4Ralizuna 82lo do ta tmuxo 4tu @o 6=zor3prohUl6istrpor m0app@operbe árbol 9 mIvBGKXrecibma ^6enlace er 4Hs 0 Da 14JQbIM4>reSere comado ve_5cambi4!AXj.te VRservicipaquetVuactuquive sW!^iadWescriElicnativinicivsto 2oque#Etraadoa<ada zoT%wxabre Al as 2cL#1EYcgQionUlaparvermanvdciontiene 1cw0caRMn8S2G~JStvH2atenk.y8I1M1%, le3da sin sta es;Qa Do F1^o v0! /TeW6toriyifiQ/Ja Dcargmin3wfaltQxmW8o adi7EPetS07árboloadQinA0incor^toCAQtint(g)a ADhg; B7revisarribaa, . Hbeal, ZHQ6exista. ca a a 1zarlag. 5+B1/ 505NXoCu gslaLKN jX!t3hash6antKimaodisco ón 5pudiariNo adorrec70Fponválidpreterfirregdi^bletXrutdadTBcoys. on pia Para hacsolo H0da5mmacmcV=2g+UjDzR0luego zKectM2deUadra QEvezQPactiv, ;I2#pelige canKese0o;aén 02a EDULM3%, wsi ITzSy TT^ováliscd4:, d4OKX7Sqc+8Cu@8CZJ, ISVt2coGur 1P02coGzWp: qX5oa Z9Ua Ya Rxbcódig3rA>sxsicoinciarchivQáQtaciónfiguidentiLCuelve a Fo DBartefacY,vFf6XbarGFvincu4>eNHhay Elt. GH-indiLservA46ónCYVNNAZ0an4iorIe LBle L7kL) Jotrxmacos the a Iinstálaa 81;U2didaLVar4_67ece Ah, aAf@63Z. +I7G,IhG#Cgy 2npusV:1Ov=rol 3-I6fallWpyX,#piE-/FvF<f#Icle L1Falt0PesfhXQYSTLdeja ymaz9res1.zo =a 0+xGcreXsigue naveg~lanz~ !bh,Preemplazmktop3iAtodavm%5corrij7#8Niinstaejecelecble xifiunD1e zVyEraRF6Q9brWpletmismo dis1iGZLsulía erFgenJ, AGpubYCbEO!H@WyXKiDDF2warranaproS9ansr9<dPYn5himás salida yej:bMlonuevé5o Bine0cenLtrDC5moQadAP, o _%JAF9J/sistixfor03servabHD0revisi=>3I ;8doU0PHmenúsregumero adJistrseguns+DvalorsuNJsuma5J;n5arro 70ua B1Z1iDreyD1Uqué 4#error4=2H1E4pus2X5^puer1pin 4v89A08QAgwMHc3x, ;3z^S. Cu3GFPIg6oncaBF#campcTGKGex: h9UEo: %/5origI!KG1/6ndj. jkNFSt173vi:: 1_;>kDZ0escribi2KKGTZD#hibi>_aPL1ZMad,6abri-in8Vus7,E8ó. EGH-<=ejeSIt6  - AjVRzala3shelu e@~  1) mox dy OTl4j8kAFall^  3gmy dupY~FUT!taQ6p<Q ZShop!eseo fhVa @ario WvaUbQdeterJpriNauEBfo 1viMZ265I7, HBO:PR60Ma 0nd1xIALociJ3VY3c=YGCQNS0=Dfic:-Zdebe s3respuQW:<journalpendi<>K@80TCom1Elige apunt.hostmíni0RpúbYáloga9<in4rumpiarFcor^taml0Qos1ak_>e0Bmdbor40QRRmpu>2Lm3nombre 0OE2simbóY3DmitGI3KT(rol: pb Kdmincluye 4Ml8/-TcubausVXU2coordenjnT.1L8i0publii4acept4pulsdJobGayuda, TX#ductor, X: g)
2pestaña dencubrIPplano. 80Batómic7y hOl8Edispositiv@cre8T<B.solstonplataforHput~Dpati2cRnecesiformacY>dinqsecRencabez;ectufuerWlegi8/reciasí 920OladevolviMba50daSOauxiliitosr.(zG#)
itosr.(zG#, u)
iydy N
  2g1:
  2g1:
q/#
qN
qC(f28mFo 3#)
  4gu
5C>a@fz2AHoz2.EZo PBHm+V~Vútalo ;F^,+vmllo.2.EZo PBHoV~Vútalo FHtlugar.2Iu2I3H88o o8e5:~!tambilRCdbAaYn7PuYeuYebn12%kmenS0EJucuTodSCAwSedME1Cvacío %
pcxdSE0bajo niv1l; Ralíza2FuKy !V4resolxlo, K6U,: IELuego Kz.Otra cm+y#bloeE1oc!aaweciMduranM2_UP-jNar-rd4vFyNFJbK-jbles: 1zNNyDLgt6E-(C>= 2)50E-(C>= 2)a@Dbin8#ni F!a4pue0LGcaractere5LtrolV,journKy cli Vb (~ambiguo)hd,Fq:I, 5 o 6E-ejemplo: 7hd,Fq:Ho 5E-ejemplo: 6hAo hRCrHo btanc-k=7-27RBk; 2c4onj=oRru70esRruVc~=Tarsintaxi5fl 6ArGotuqtF7qt%oGcre8>KaR#tegis!JWii7JQo O6binariS7Jespaci6gbajizJQiP7;pulsq<tW7Gmcar9:vacíiUG.y t8vRevisa wLexi=o 0T2.O..8a kfuHy 2;g3AtWo 7!0L>ido;g31ODprimisAth.G,A%Gguard8pcoGD%;99 pasara a u+lBc7cn/cnlGmontq<A@j:8Epunt6montaje g#X8NOCQV,8V,87GC+3HSD7G#teg31espaci6gbajiz^N^:DROpubYX9oPR^ON^OVU^:oGl9C7GltqH6,070h6,01N51@9+^Cg.#pL27#qAx7#X2x7O,X2s#+Gl+9ePUs4%Ih_S%_@9Dfican ql_f+HzpDsoftware lO#C8/c+uGIflínepADx@0a6wfl_hT+FTGVXcNOVXcN~u#aBrexti>yej~:8A%#X~ViDR~N~OtemporKB11N~@bpun4o~F7#9oPROKqbOo g#@bOo~ON~%Gl:Q7~%o~OPT~:o5t8@uYFM3Insta2_:l.OE>XFallWJcriptográficW7N,f_NNXZRKYpee<ao 9ue D3UYe+Urw:Z/~6AfbrjDItLo3ar6l6;0~t.ppf<@pQldjs. Bdusv7Cbusr<ey fosWusv73hashJCargo.lockJ/~34ZLAQyWXAQfo3=r;Ashs3f<xo=eo=54Uh31Df<_zZW#j+l3couldn't p jlast +led 6Fof j/. cre+l jy5st, u5vif that fails, visit support.F./.ZYLAp.WXWaQ: GX6dQqbJorio~t.ppf<@pQldjs. w~BrebM.<7TJ0hacia adelanM(Au a %). 45H-3spasaste :Kz 3esa opRB+qúlti0X.@a@@W8a kfuHy 2@%7NDw8+KPKDebianNdetV8s10HuV_3KYe+Urw3KYBT7tm_G^^KA~=memPhSe 5abnC0apli,!G.7Se CpraízJCficticiY2,la0PeMLRLal: uRLalUhR,~L 9acabWPrse. srcierras~u.hjreenvmkmSd-g:a0PL<Mlar.O+XC8/c1jAJ5;miMBM5loopback<adevolvi^aP.!a3K.!M64N<FalrinyVE;oXdIn4rupRinyVW2OoceLo_Up;/6n/qY#1<YqY3qrmá5pgasignaRgqgcRdaUPQguna ypl5RW_. +uy ky;volx a <q5RóHay .u3E9=9Slkua3Cdb>T8<744f1Cúnico4e198sto4e112Ia4gfa50^;_R9=9Slu7r74#2arBin5jhwr47diM8canpc7Nyza PDZHE9Zcanpt!4R12+Bq0v+ks. O:8s2+kuaOpXt:<AbB6VBSWSi42a 'g'SWSi42a 'g' (Bomiti>L~%; !: J)OrigIR2UOrioloopback2UVersi=0+gUCanK0lanzamibvdUaya >k. 0.2#G/.a4>aplicatn'g'nHunWf!.
VEr Iv@Vyy muéve2ahí Fhd9dSvtPdan Qt8Vbdh8cj@admemP8cj@a4wM.7@1TdTULT=Tm,VJm5malfjrmrexactam<E.Wl4s/l40pc0UlHdemasiEgrandel,a _gl,n<oo E@,rm,nl,TDyinBZ9CZtALKlLoZo 1dIl3I93I!x62SY~@8l@OlimGl1DX1=~9le corFdecdBT7tm_@1clcdLT=0_4pe 1WiUl1%XUqyUh/9awti1MXUHMXw5NJE!=3mapW.ZAeQya 9ki:3o4xooeoo5OobligaEWzZa lhdLtienIav_bJZ!d3.6yA9QJZ9:86bloe6Z!dmetjS0ZlLSmetjS0ZysF2ScZUPxep.j!=N,yURevis/9awtiz%resuelvp1#8marvSi qDmodelo edM_ja;PJ.aF: xdF/cliqNyEm+4=Nrespu6=ccE3mM=7mW<u7mM_7O:8DmacosDiW_jDcatPiFAjpepto, Asu;7máxim6dígitosto, Wd!rclavHsjs coG5.o obligaEW3ixA1ipedido3ix,5N tW3IDJ2clave IAnbegrh3IDJ2clave I,ZIAjpepZIWD#tocoliGC1!fue ^haz01analiz:li4blanrDjRFC 8785 c!C2FN A(t RKH2F%)adejóJQ8.duranM2Y,. VFfz.¿j%Z? FYo %: Re%variSsalSo 3o distb6200 c .h3A2< Zd'%'n0n5E'J:I' xiQN< Zd'%'n0n5E'J'6iIa/ERa/ER; zaC2AabsolutnQoKCJevlóT3OmiM^9t u5TX=3:LNisiguil: ks. rnxAa o aceptE<Su4Iha.GeligiQgún alGeligiQgún i(Bsal9L~f!@)GdetVarFDuBoarKni !sG;-Ww:. Pa:y 8aráJ+X:.AvisoUAviso: Awó#T<KmontLAVG4^e wpantalla, waudio ni 2activiBJwXo ha49kdHf/.CuTpcuTp5/u40elkB.F39e0ktivo -FFo ks: ra rpuedHqMFEcY.3~BNUiC/!baR;pod3Qtarse1plan DECOusariC4fue NNH4LzqY9CZ~^oQ6fHe20w3QKjKqkRgpPING6Q7G^^script6QK!wY>malformjfk^Cvn acces6fa0T24ifk^Cvn flro i3Md9BtKCBn1MA9O7CBn9E2v_9pDausencia -NS=pHJC-9p:-6ekQe M636Bp02>73VCgyKkkCCflro i3cYe1^eBh7cYFh3o.Y4BtV_catP6D!Dvi48Hha;.cinHos.vi48Hha;.cinHos3~RJ#ducRC7aOdpee<ao O0D32O6Aews2^u;aRJq+y kyB9>edan harNDre7RY4f1,ELocationCambi6j6< fre7RIdoPkP8usu,B-%Mjy CesmKabierta. 1PmcC9Eag<Ame 0q5.1naveg:wha.PkP8usu,B-%MqCesmKabiertvnI5 %q1PmcC9Eag<Ame 0q5.e5L.2DAsu;a PbytesSe /ABsab3a dCBecIk8osEjecutaAat 72;sona 9vsus8F4paskEZkOS7esa ;sonawg.¿Qtre ER? FYo h1X1ndebe LG7KX2 eHX2 CiguKH1bs.F.+K1-3nB219KC-núN(1-3)nx9KC-núN(1-4)nx91bin,Yv>.B#OsLSDA5m+SLp_-Ujs wS. ÁbrefB8q,y ^ir V!es.@kSO6fmiZkdiagnóstico5i+Os5omitiWdy 1aiOo c.a470BP(55aba :5obtuvo I)
Clinux:

CN:
/5jZ; 5dejMtlugar%S41vió; vFQtqc/tarde5VM-U!b^+do%>ev5;+c/1vió: Oguard8pd9v/5+dMZ. B+darlov9 Fwcubj47root./>: 1+sSB.Aa./>: Ocre87hTIiCApple SiliLCatP6yNF:
TCi15 o posterior@au>ti,T28KBt01. hQ1mecanism6prueba #vocMEf KoX9globK7Esa opRJapYsv^linuxOP>L. n120,0i.OP>L. aii./Xv>.g=s!3;=wACY=weSp6zYO1hJ!=7N<uszgLS.u-Z4corFdIcML_s!3;_wACY_weSp6zYO1hJ!_7ODficXx%w9GIo@T4oS!4K1i%ky>errahírFBIVL4>b7%koarlorFBIVL4r+^z ^i:k;V7v;9 F095Ie IAdon09, vquítaloBsvwMy >list@usarse#9.,q_zTrPB,u.x ytM@pbes.v>k#q0TmodelvUG;-Ww:k8u~qv!sv4wówPaJ.x85Nn6/sx85-Sl,RalLp_-5Vn solas; ncjyBouNre%2@Y-3N@W-5redirigiM.Tl,NNHli4algo distb6sxCg@.11CPeMLy2HB0y 6yHBJ.y0Mj0H/=o 96X.y2Bb-eo. Revísalo #primero.Z2ahora 07.CS@a8bpor9/bibliotecp949n zasvlf#vKicoydo.CjIer5>-UCjIer5>%(36:g)1eTA1eTOX1fOhash214f,s14EQo realTks: ra rpuedHqMFEcY.TeAY9muQre Eenlace. ne52%kmenS0EJuto.Ma gsegun2cd%, R ^iz;9nvsH8ningunWfdosT4ozs9.restaur8l%aEstbGIoBsEstbG>wz9fun!Ho antes, I%. Ba^volx a <.Qo o1, +2%Vyy 6-z>gk5a llegsma gv>1zP2envi85e2Aa.Qo +2%VGy 6-z>gk5a llegsma gv>1zP2envi85e2AqsCSBOlada, 5O28x9usa -.E4y4pue0tX#gra0dkkt+RmSz6xA83fijo k, 1<y HxTA.E4yeinvMi6.xCg.3invMi6.06yxZ@usar.:ZndA pgk;0g3ar6l6;3YX3Y0nxoY0g!SX:K3wK0/yW/:4Y6bfTMjsZY6bp.Wn=au: begraRXJduqb63o fu<33ZW6/Du3Du r;Ashs:DbfTMjs3DnxoDgoDu 54Uh31DDn_Bag6qGbA:B8qLmn2%mFAKfinm-rgenerK%.B^ir <8o:w9ema, ag67reposiE6FUVEr ~oyD=7=rpXK4segura=LfWvseguro=eU1-gpolíticWO;=JoK-le L2políticWOoqI=YLfrutas 9adJistraaDPgaDPWMlar7HM;2_7e1^eB7Jo1C3Er8AeqpendilZ>3Er8y 4gcG97da. h7aFhOea.p;l6nlArgumbo m5RutmLocidaUJ<4re5J<0Nnre5ArBoF/#UArBoBuU1r<EseNURLn_Ucea.NURL Lffragmbo IJNURL ruserinfo IJBus8f/s I6flU3Fvf2varianMA0PB!VerificVcd;;u.laron4lóGjAa Tubi,final31O9w9nrvsHarBrC5Vn h: ebuscan _H-vn smnunr5reaa h; ZHzcVpróxi0b 91x5aqWroUmahora 0~.don09Um0h: ebusr_H-osZHzcVpróxi0b 9m5aqWroUsTu x5oMtubi,Rm0;o tG>élzTrJ.w0es
SOLSTONE_PACK_es_419
}
_sol_load_de() {
    _sol_pack_load <<'SOLSTONE_PACK_de'
en es te er D3einist D^ausDSS  dSCFt 0 d3nKE1dS Ad3zu Paketi entund q5B Z 1t dinW d1^I5 Journal1aufwurn265denem schOfung d^Belegl-oJd0en.ierüMfehlmit c ionBseit5e pI6AS-Ut Appterderellhat vprogramm vor^Bd^3WU 5faktualispneu2hrvergent3Nstone estkxund6Fenn^jamfn2InVkonn2 :Dim Tsul~50Y-G 3D2Einaus ;ne Yis h0Y5yBie Vertmuxqe ^ U-PRmwird T3Dsm bFals ort L3enV453p Stare~-%de t Fvonhhr~tesktopgelst-Y 0wbartSob0WCBPm ZgeuDt1sSYs etitäD5VErst5vMSg51C%UtXvSchemaichas werebelegt01 et iültigPak4gehörch altDatei Pv3her, VNfernprüfs Cindq erfor,HF=TSvprogramms~, diVFqU2enEgeb mkow^fehlt0hgxDsmM wj_ete0^i;QZfüiesmiTun+journal diCompuannManifesLinkzu7igPrüfle erneut rrBer erk d0i1, um ersT1(S)ware Anur al pt 0subl21C Fun2Pfad1dokXu D34CZ-PmRCtesmm1l@Te </, umB~d na8n+zgbet.Al-fsignp2~t stallbersolXojNstonegeslattforragReleasstanomponnativQch0zlnFat. 0gZieldatgecaktu-e ignaturisti0u8Dkta12AetzNhäl,BL1Im t !is0mxweizur t Ie,in#wähtiebbkz/kee  8dimelÜMer,e 1vom endin en, Cizum D1qGUag9D3VJhaMassP-kBd +sAerfor,t L-amfn+ZLAusgabqHq!r5e sIDownload GeDH ohne /ge b4ätigTbIM1ehmigN v.HGp18wählt, LatuLpstimm:isMwYbaum 8gewähän,;NKVNdatei. Nrs aBFDno8obengließ00InWWe enn6K.xXcoppelbrauchinIHe W0Ge läss6stkonn2F0dlK0beibeh40pEass EJArch@Kan3enangelegD70n8KerhafXla1nrs nutzen. urückischan s, aM65wern den,C%Y, CuD. 74SL_muss abl4dwabzul7ArHPm jif/E27oaktu-.X<vvXCY;JQzOpPbeim Artefak#n^MjFMac-SOot <B=Y4rxDatensatzFürerhalbthe ordngefuneKVenm!1#iZeig3MihrfNee Qe R%Um 1gllzuUd abLs+ selbstOdfBrows3Revisizpzu#t 4KopfVL9bank; yevNKbleibt Tzlnöffützkst<mmenTe-w9ZuUAktualispblt0Jre ssuabXlossal2Manif4Dienan,Jhfdenrt Artefakt2>^y0su6r:ZmacOSmanifest 5s u-e gnitXos:hanA0abUngültig4Digesk ;QyZe A dXrou2wurnWFF:Ybaum.kIo2behzhNH~dVj5mMacmProblflesxDaRou2kripMenüSobaldjfalgregulär-vollständig(RollemehrweisÄn,ere ächste ,en05enG d>atalog3durchesTu0K2H1<ACA80Oantw, 6BQ0uT+6unqC<YmvfT0. Vqspr4kLs mm04fU2VYs4/sLber rMowa df7zHUmLhelr_7vslH,AjfQK3jrT^j8O39o6t1Est:Qeh9enlwT1vb sSXBJKEyFawirdr0aL, ; 5=bI4Z,b#7tienNs   3) c;een) .P-h, Q-  1) Programm manif4nt 3ogbea5m/@tFührDownloadEchCommI.t tet0P:alNK=iehe X@tYdgs ie poe Es W5Nutz9kdzv2inV 2/itektNpack:p4eZs WK@Tp%-=cz%;l2=>=+.@MBootstrap-lC-Sidecar Adresse dHilfe RoltUrsprWähtlüsselerfolgrlatomar Fakzeptpt06Bangefor,2ei100botenge;nThgxe Loperat4>ykbrochen3qU%-mRux;KVen2IL2we6a <>/sinUz,FHin+gr6nachE:Pah3oTt2bewahre HDat5ame E81fal.Tab defIaZu7igkws1nz1bhc8qx gemachDo, drückT._liefer2Wie,Duoordinate , G: S)
HLazwumUQdmwp--VtreeO!Gerät ktn!sI~ Kerzeu1.selb0Programm6Zs Disk-Ima8stehAusgewähRno>zt OTerminWei+lwLabfSe Koppltlinkzall1a(9a)
zall1a(9a, U)
zYm O5
  2v2
  2vl
snurBa
s.5
snur#(inklusive >al, smODs-UmUi)
  4vU
9Ausqgr6XHome-:is KT#ANfI- @~TO>!Vc-6#L k2B+shCPu0Dana8WsTujY daj5WoTO>!Vc-6#L uKD1stattdess0sh-.Tv#~Tv#tUm8vfertigzuu0mD8E3XJ66au8A>mPlt+mVAtO+mVAtA8, PnJH=2inni iMinu2+Alt0eWS >Xleer3fb@Az1t7en
xrS^4systemnah0BootstrapC. @xB~Zb62,Zum BehebenE4E^j/j.Ne 7e Y8hälMSperre 9vQ@lRergi0währ>EB; ~bXt/itekturIo8PRm Ltaau: 2, 5KSVKTys Ft (K: >= 2)K#uIFt (C>= 2)RHXmL kombinpenZ darf 5Steuerzl0NhZl Ocli l7=>vzwig U0(QKsdeutig)!Bc, kh, zV6, X#6Nl. ^BeispielE7!Bc, khVz, X#6Nl. ^BeispielE6!Am~mZsowohl ,QZdau8,L8beanspruchtm7>;BY#~NeuesmoDMdmZq_ZdRoo=2Sh--V_dsyntaxcCT@DGJ^!;TQnD3jCT%7X<2:is ;vGMCvF<7cQg1G7dw-YiH<GIbwsQ~d<7kQg1G712P!8geworfm4lev/sQCworfm6knO1D. se dxRmcPo r.LyL.Fehl3Tr7/ivICinjinh9sadressp2cQAD712/iv !AD.6inbUDVorE:nahme JSC5KopS~v1s Q~erDG6vMsv7/sslsv7,P!5Uunn0hIC0Nhängepunkt M#M4AbLt FfC+Jqx4qx7x4un0c2kxIbwsQ~dX<DA8D1VLH%J@2f8,H%,ks g8DQ8zCabgefSD9Lk8M!abgefSD679Li.s7AC79Aenp<z#hat, #7.EHuDwJqIY4r_dIA4rqIAJ!DA9BSA4;e k g~Z.Bunq030.o9Tte wZuki.Qo9SGen.Soft,e oz~.G0kc~9!Zeilg-#OdISh--ktf0i930yoG!p~4eH+JeH+4fp!%JD9Z1sngHandlerH%6inb%#%4LkVNen3=A=9temporär- ^NlesgHM4D9Z1sngZeigerH%Gp!%Jagefr22f=HyQn!MJD;yQnCM,H%4BJk =4!kabLt =3j=,ks g=DQ=9by#anhandVJb1D. ne X_er1Te.#Xr#m9kryptograf2e :GMWqRqC1KUen4f_d Wexhpt@ab30pRmd3SymlinkchCPta-Bs drNy ^a-Wt HIrayEW2JbdBCQenwtägwf3I. um ,5zu3T<Jsucht -tägH EfO#l. umSzu3T<RaCargo.lock-AEbdMWPRUK8iEbRW1paaMUoNträge WdeMUAfUHfURdZVxJJbFto;EajinL3couldn't confirm jlast inLed ; of japp. to r5L japp first, use S. if t.fails, visit support.P.app.4<q;bp7Gk~Eru#9;b<6  - ds: 8br: ds!4Qu--<iPdBCQenwtägwf3I5yvber j!1f/K;o4/ge3= .a _vG0@0(A6ält+c). ~beaw8 du2 qU0hastEBO.e Opt1j, umj_4e AKUo:LyL.Fehl3TrRZkeRIDebian-L;0K0venRIKx8_obBDi_d9I Wq99I W6kiQzugeketIIFNpackt0aFlUn2AbX%-B6t;tet6kn0hBNvy6Xsimulp+L-StammQKRzVhJAP.:Fen:I~:F!~le H:in df!ab,EgeranZ4wurde. w8 du ihn ltE8:I~j>=2lei/Ports ~-üb3Av+:RzVAm5p.zCUD.G0k7URL-_I6.WLoopback-Hosts zuzigE24Status tp44Status tVHerklanp44HosoStE2Inj%2Fehlglag : TdHQN0Zeig#Inj%2Un+brechiE/ FZQ+vYisGMt X_Mt WY3W63Rolle3^3csvZukt5träge ^0352Qdlr% bXtQd; pbOke a, be: du 1uEchstQbdn2Osind OZu7igkws3Nen+l67t wOlFa5deutig0qFhYy9Fh53PFJkphaseFtF.un;te9urD2I.%S8X2FOKandid0AP9BGMV8A6_+HYene G4;QyraY1. pba. obBPRm ,d, Hf4uenHB!k WfC^me YFQDsu8wahl 'S'su8wahl 'S' (umjm K6inW8L; MögHkwenE3)s:-QK9NGQ3Loopback-PiGsRGQ3@GR.2fla0qB%y.R60Z1Anw>tYis'S' 7ozuyMögHkwo
R7beschreibx; lanH% D@Opxsc dorthin1qPaszv B0Fvzwig la0können1IjenLKGen1IjenLKAen1cOA>J>HlesenJ>zeigt zjhin8e5;Gi=OL+_=oo1au XFeld0=5i-=7WxQFZ=6Kgroßex5e GexL2OmhNvtzuUdekI@1a/deMKin s>Cnr1aY<GsQo,E>YlC-SidecarLRLADfLFK-0sauMe l/ qahjPJ8f7GBN3lp7iJ8fzeigt zjhin8<cVqs hffYlChvwPlQt; sieh dir ihre Ge zanlk2hvwPlk+-Kq9lMn-K#1d9W-zukyRUK8yRW1p%YsMEAfEHfEFK-0o;CH3g-Nh4hsymbol20q9<it d9FeldIR9=R9Lock-Digest d9Meta99Metad0sind 5 +;lt3lqMsiErzeugerVPGl6l:t; sieh dir ihre Ge zan. nhcg!c. W8BMod-inV>30wurdeE+c2-.  - l: 8vr: l/cli!Neu4e R d9Antwej3_4.O51FormatN6,AUNhaT^,!PUN6UmUH-KCermittelDH-GIFtK%kz~JTWKzPRY.Kviele St-enR0:oSchR +Df:RKe Feld04:/YhWKanalB4:/0MnrevisuVr0YgR-ID5h5Uet>inBYgR-ID5dR5TWKzPR5dHProtokoll;5E1 s5:=ParserE_-Positivlhe ERFC 8785 abtehnt +7:Cmnens #1SVNs. N 6#ub@Geu.R, währ>EsMplötzH>s Z. /e Bj.=zpen? >ormmc: Mehrstufige JmNr-200-Con+ pD29K8MSExk, 'c', h;>@'L:h' gdsB9K8MSExk, 'c', h;>@'L' ghBfWertfWert; s~~fabNu2YpfadZM s%L :8B!Y. Es b~eaL-h wegPaj^/Udardmäßig ZUt.We,dNwes: Pe.s4@Amnimmx~ j>a >I4eblt4eblt (umjm K6inW<. OptuenL)4Se;YxotZbnoch4Zgin#cFt.M7DcCBV-HoHintGHint:Ib>4jre P/5gehängt.AnimmM5 dIBildgirmPXAudio o, dxDs-AktivitäoNge1, bis dudinE% 534.u, qeu, qe<dajI3DkzulaeBetr#ssystfAZj3LtmPe:seTX9OXKlick uMRD.PM7StGJEE:EAusqMSDPlanVLbers ,>w>xEcSt- Q453Wnr9=yinE- hr094Kf3CHb1WFGenPING VKf3LSl%Kfers @AFlLi.t ^bu~0!Zugriff5tOO;<u%bu~0S; U<%7,DM_e2Jktprogramm 7Zpaketr3k2A7Zxh~d9_/de2<Fehlg8@>50Formatxxr@2I.txxr@2GefWOi3HostVPf^fWo->Qtf52z/>HL8CS; U<%LwWtynLwys~75QW7GBYk%YsgVorgau ;lui:1ommoVorgau ;lui:1o>4PQProduktus-rEAs5ÖffNH3_dIexhpt@ab30pRmd3symbol23qGJWh9Z;ByM0; pNutzdVke wsMaInE@t>eyraLocatu-Hea,uMj_VAuthority bei iJYXT6M d,yDAn/eamVMzn+s Ol-joffoE7PezxAgN0EBR=Browser d<=+s OFoXT6M d,yDAn/eamVMzn+s. l-joff0OP^D4z HIE7PezxAgN0EBRpmf!OFoZ:BAntweqgrw4tBytesRqCLrkeit Kx8o/e/eVBdHP#on-p3^0i, mqgibIOr~/!e d.e P#on 5Vy!c..0E8qen? >or2Bm~_-1-pTarfIFNhZ_-2-:Ol_-2-5; Ev cVNs.l.; s5Q1-3 w;2: QeENumm3(1-3) w9Y: QeENumm3(1-4) w9Y: <Binärf 69EntferngnAFZGeS d5WtG1S 2Öffne sieC:H0OfKerh9oJVorgang D6st AF_. beach/Diagnose/dik46ssiNvMOk%nW6i+.4AbwlM^b(;t4kerh4h)
3WLinux:

3DMac:
=Czbz0; 1blieb 3>PlatzmZ%; VHYspä2f/8mbehZ;jTg#0cStmz%4Bal2Q~=c%: xNuip1ut, CQplerDF. um 1KpTd+k#XKonto 8, Fdroot.F:jTg#06AZZ.FGt13a NC%tSilicon8Yk%:
3CN15V_er4AuthNif%Mqj6TeilE5. !dsJT4mechanismus 6^Qglobal0qs absrH rglag0l7enDie Opt1gilt .WLinux-BenJ!CZeD. PnJw:oboJ!CZeD5nwz8.Hb6WFZNJCodesgNr3B6le-IDNOo1;teamH;i.ake0;77,!PJ;9=zbX0FsegJbP.JJCodesgJr3B6le-IDJOo1;teamH;i.aS;7PCietif%Dnha^:L,h Ns~3PfolgTfc-Kanal. udeKbeh9TywusLD4-GP6dt2uDywusLD4-GPb=XNV-2uKKFTd++X8, wod,jY deqno9i, wo 1xOF<^GZBc#O65satzZB/CHQjedo8Fu0ugc-cCPuo7J/6Ne0ORGt.7v6>4_s<Mod-s tgin#chUm ,HT8:IcPo4ZBvcUt.M7Dc.7g-/Ft 5%s7g-/wende4N0@91@=y; Pjen%!,K@en9a:-JF@t4aLbaußi s<freigeUy:dv+twet9- qt 9zetX71dxA aL.Z<VhJAP.IA6^M, 68A6^2.IE, c@_+dzTe.IA7q 2s<+sc.<zAZj%K@t.JW AZstart_vldBibliothek~tpF#sIS. UxXOV^7c.JC=Rnehm!JC=Rnehm0(Exit S)UqCPUq@gBU.I50Dig4-gUa!gU60ech+YP^ e:seTX9OXKlick uMRD.V^ItA8!IJ8zuU0P.0Jinni iMinu2HI.3n2r7S@S, =XNCnc^5jbeie,h Ns~~Z;8/CsICF.z1le1RD+.:GZ. D+haT@<. D@funktupt .wSzu:.27h-w8!1uK;odabei i#>, =inB% bT=hXjh:yM,tet, tangt q#inUY. XRy06W, /E.dabei Z=zbT=hXjh:yM,tet, tangt q#inUY. XRy06W, /E. w8#Zgektt xktt ,O OY,j=^t.DzAWjBJ!RG0UmBfP1_wp<J/yOSPräfix,EO6.KOs>v1.DzA.0AinvNar 96S.7AinvNar8b9z7w>x.tes dIn >e5y HIrayEXW2dQ#7QIArQIHQsgRaXI d9I.aXI RU=jU Rt0es O0J29P4<XqMsiErzeuger-kP9<X6  - U: XIntegrat1j3r: U!4Qu--<it jU d7sartefakt Rs#7Kodets#s O0J29P7KArKHrKRd4Wert yFKFtum#AhinzuzuhW8:umB:H_PHM<-Bam Ende, gewöhnHM.um fqyUpder d<Systems Kerh9_hge <8Repository hinzuG7kQAg7beschreibxCoxunOer0_d iICcXunOer1cChSDPJSJ!vlinieC0FSF!vlinie4k ;tree-Qyi_naußiVd0Berls7pfad gi527pfadIgi5pC.O :EQetCtC0unkonfigurp+zT:ennQP<unkonfigurp2z.5p7pBB. ynDs~/ +/s-Handl3X_/s-Handl3WYUnbeW+ArgumNGUnbeW2RouteGNKxbeeGNKxbaeeG_9ur ;5G_9ur WUGL2Wert WSE2_+URL-_GUpgran+URL cXY1FSmNGURL cYe UserinfoGumB%s inm3Sh- K^!Varianm^ba2 AF5:yHJB, be: dudFst.blclRcanyYyOrt %Ong8Nsnc^1nrGd@6#@=y. -am Tag such0,Ei_.OU0l. d@start4nSp selbst _.B_e Kläuft Vnw0kT<Ys. so 3-SGd@Zj%K3>bisDig0Ort @tGd@@t Oy. -am Tag sucht 1Ei_.O#l.B_e Kläuft Vnw0kT<Ys. so 3-SGZ. D@bde@t, wo 1xinM48/.:. nhzcgDc.dxDi
SOLSTONE_PACK_de
}
_sol_load_it() {
    _sol_pack_load <<'SOLSTONE_PACK_it'
di to Q il n>1ta la pvè F+re zi0@j2un u  pvlo in inXGIl conda 4j249che 5una le a : 5ma  0sta30FW2ag~naac>7NIe 1 Iwo 090JCappil pcorul'La ti desktopte l'kdeler ca 0kP1terr si uLtodi1o dalminelmi u_J144ja1jourX02ale L#X1ariserha 3yqJHeli ueere X Dt85il_i V8J^Wzzionenty p so inau7B7wta437Y, /, Jto4Xono 05Y7vestquoà wstoneme linku pla proFKIe-19de ,voce z3tao 2DFe vaB1A4 . Y7erI,ssisolvaltmuxwst0troentipria057coIUsc1cadirectoryPvinibilepro46utoH0dfeso caregistta.JB2TJq, -queAD,m231h5ap2L1scheVri=vallaacchetmanverricev pHcompKu6elemenalberOHprechido file di1onalsu 0ptoBsua 4xidMon 2quelindisci0nuovo 4dZMCaBwo firV(Q)apri Ji5Al taBgesano 3E. :. ;oQo/ j!1se Q. , VlicNtf deiLti<1Pto4può on N>L1giorl'lG tiv4ksRasposupdisLfiguralicave. risponnrfC+ro ad avvi^Wcgrizzi.-ra ernL4nBde Nsoml:Lo tena E0MQ; macosun'all'3DscGL'NPtoRNraL'hashanna %VfirmaoppuB6a più caXe salva 0J4ricodB329Hi . 7l d2d3GX^ ,_ro oc, zmaPta7CBeRPsRa SJ/WqB+pradeiLqUAg796o 8JCAoutput one bile pov1Jsinmlficana1aMutz8porta82L!tuo modisuo rimuoJeg7Ii 7bpubbK6o gesti6kxtb2ve 459SlpN!Aetta3e via ;2mac esistugO59operalegg9O8>auQusa KutaD^3one:A) mleggi<FQGo crelve0, poi imma%discthe erroori%erratocodice a fpoi 7risenzuno 6~3-sostitui3tfiwDcscri: cWcWnI5olKKano QiIaK~sREmeJhIattMwgd:C%l8!nuova Y8y.ta.Bf2/Weazi!h.y<, /2rKRSf;Odatab-0Lanno61JM+ruoHYfZubCDvatoGerLferma/C8:;Componbootstrapsidecar NevIuTtettuK~21coV0esegurograes1IifZe dOxidraBSpaszVriTMleid#tienZuoQo ye gine @jNxase HstesLIl_BlH+%disponisi0untaOE2vizi3EL2Il p^eforma77riuhreviF_attipWkbmH+YC@VrO-lroati .HaltEMutX6riwl'bO4campsci 3Rmrobleloadvol6f>B0nodpra !qseLinzrogseC8Ic1co 3He5=-ino browes2e BregolaEseguOri%sheltaGera a i uH9H0y9in06cosa  perinXltoreto. ché l'6ma, un_sopral'I2e l's2o 8D2areA3V2O3japersul63LLPsull', pOd3+I, gD@sce Hdapda: z: amilo 3onex, qe%AOnu0K+L'arAmKKRzm>5m!vaNFe Tavp,!vatopV.l'crdeE36bpbgOvo5,bhdHx5glxtàCWPB#;  -   1) _0cVB+YfscheMA!<<  3lRk0U1sQuop2f;MdaG pinzrottaxw021.!GRySSUkV6We 7viYhedirecdup8hel8tramis.G67JyK1a WMd2fBmdGVa@ritbhostultiVreIayLoh@Umo,itb=esozminale>e F=<O0Sc o#ivaOYdeve e(ruolo: URL backbundSfuori TEdov'duransmal2dopo am;Vtalogo 4Ls#to6Nncoordina6L2va Lnes=, quin0DcreaODrend9kZrarB3runtidR4oAnumero L'XaC:^5_UKTFVRQal ~uSmi QGKcommitW; nessRfayPnrTmjprend9ZQaZro%etàpzTPu fg7VnoT QaccT1~simbolico 4l'3pr^Ic1co, j: Q)
ImoUatomico anUOV+U9Itoe X"abbinQdi4si1o"Gpv_Z.4coincidiattaforartefat1nuGD5#qui soJ8Bri%st9gibl'inteXUn +.ag~na 40FIsosprimuovannoseWabbMcollegay3restitui1jtut1ciò P9;(@, r)
jtut1ciò P9;(@, r, y)
jtAe l=
  2lxZ
  2l@
pr
pH
pG(include 3A, do #Qr)
  4ly
OKhod8-BL:W:ai@CaeMz,Tr:6Jr5>, 9:!sx. Poi /766.eMz,Tr:br5>, 9invecq!.eI.eI4:go bBt0/WS4anPY9;zZP^5TxPS4xPS4t^U~GvIEEminu1xTutqi b3sWXq5mnlaha6aZH1vuo6IQ
+XAg3gWbasLlivelHZ; b7uag!e <xnreggere: !r/iL.Un'altKkY#blocca67Hk@g9MarLNx; =-#Hj2a6vucfHX<bili: tZ, l=pYFLtrat10gI6(l>= 2)XFgI6(l>= 2)g=ecombM1dTo 4g=_9caratzi 0Bllo@923@ e c7insied(vambigua)Xr3u!M!, 5 o 6AFesempio: 7Xr3u!Mj o 5AFesempio: 6X,a22ri>Dsia d+8no sia Mf7a pHto2;U; _4J nif0nuovo2qDTt:2qD,tTQo uS/g^RsintavWil o ZLPtaDbBv=X8vUVk58vByDpRHSparaC=tet6@YkF~5Y/ pubbliwdei bin1 5DpHspaziilavoro RYzB5Despell9+o q6XDscarsevuo6#DFe :+Con!07Wo UF.NFM%iali uri soUe FDa2.IkIaj_@Dal'arTvinqto.D321ipRcopia 8xAn3Wx.Z5Z.xXZ.RXDmons+nEBun pun10montaggio C.bF%N^vaOY9F9F5ivaOseCinv1a685D=tegg9Hspaziilavoro R8D8eR%N,eb6%8d%8dy8e#DXlD5DXll'N9:5:l'N9:D:E5yQ.DsP3ee9assj3mLX534X5N@_X3tA9oe!%qOExinMleti 1oi p>toriW=%etbZoSAi JsFsoftwlZOD%l'i~^!o=XoSrighe 2AdaE0oNtua iloExXoUVkXip_8%N^p_8%B4CX.kFgesuB21.b,F~%,%B:temporaneo 8cDBkf>uB4J-i5.eb6%.3c@C.k6oBd%,A9B7Y5,xyBdy,#D:E25rispet1mta. InX0RY;j.N;Je bD:crittogra5mf583QGmacSC_Ye V@sDv#Ke A_Vrela1a hEKNell'Oyo#!BHray 2K9~cBP>~Xieri si^..G7varliS5Gcerw9he 7J IWUpiano@p7impoXHeS5cWCargo.lockGKL'#6o !m/!mKr~!^V3<ti~!zO!BO!hl'#3to~rItonhrttlvcouldn't Lfirm tlast tled 3>of tl. 1retl ttfirst, u%+if that fails, visit 5port.c.l.gA8!V8dcui j=dottoS!Wir7Desktop HrujvK9~cBP>~Xieri si^.. /Jx8Fre.si5zhmIavanq(qScedfa c). =%. %hai pass><Si9#y7opC83l'5j..ZL_44to; Siali uri soUe FL_Inso8LfronsSAi <Debian8rilevl%t9L6Tt:L'k_aL'k_n>associ>,gi124N1T0zZrattoAtt^EK_8C@DF5Serve Rradice fittizia :83CZgyTMm2ua: .uaUau3CsdsvP#9lena =v%HTudi6: .MEb, inoltKSporsA>Q:g:Thgfre.N3D%l'i~^!OEqLs#1m84WloopJ804M404NHL044e4a8ErroB;T1eZubb8CfenrjInzruC;T6NMykP2H6UKtxA^EureManw.xCQ_33WsbagliatoK218x_hQ^ivoci 0assegnaCCQ1kwktXn-takw; VE5e SKusAFretnwCi sWV5#a aPgchi Mqu~kdipendono/@ ;91ra1vW5:DWhaunivoca/,h p5X/5el/Nf-80/o/3Uarjimp5AaY:;53candid>5pYT:W9;fFcandid>4haz8t0+VEJti. O2XbiliB%7L4g#Ncre,GabZ, 3qadG92USOC0bca 'Q'SOC0bca 'Q' (8ks3Pu6<; scelte: <)hGrh0loopJ rVer=YrCan~0CcoUg.U. >#fanu,xstessa.YKf8ro'Q' OtKSscelte.
Y;vi<; sc1wxe V7lì 6Operwdue Jr4poss^-r#insiemedBGBogni .ZdaEMogni downP=;M5vpeCOm=pun6L0/u4T7Ji/Nfu3%E<B4^esattamfELo 5uBmuO8+nou9!ppo grandeuTRY0uTEWo %00+<u4TnessEj0rOasev-@ npor6R.eqhv-@hIHYo vpenrjhZKhIKhAzrhAh:ZNPOMpuli6Z,AMV0zNb6=An>associ>,4CEm=Apun6L06h7kFe AZBAftEH%. ql'^;mcfRfcaXQFg Abpmappa V6i I/IKZ~AzOABOAh:ZnhZmayloFA^Es<j~hKLi~2mL'eW~mc FlockW~hmetadE0CZI metadE0~4sWxi0ogA8@ V8dcui j=dottoSAWp+;zi~EH%. Ve0l'^;. Dopo avvI1Oma.+Se tFmom9rimaAinP6 priVT<.i@7JourX H@/cliuL'5YYbpri4APgwl'5Ykr1Er+nErUtaNdetermMOY0TR0TIta7U0caRi,U9X@ni5k3dmavmicifre@nihJ^Pi <sorKh@o ZKji5<vestoKjihXQGsKbL'ID NPe JMIinnporatoL'ID NPe JhRJ,U9XRJbRfrotocolHiG1ManifZ rifiuta1, parsvNwhitelist mERFC 8785 oJl7bQG2(C9+bc)Yi;N7q. gi iL.lFF? B_o c: ReIaya ikqo xdiJLM200 o MaL'3h2'c' M6^'<:!'G3~rL'3h2'c' M6^'<'G3~jdExoredExore; qadmLaswu10R/:4OMP=Rx. Ometq!usaOmo,ità predef;6xTQo uS/.NézpsnvQ+Yo accet6E_yME+YEb.@hai AalcEdj@hai AalcE~(8ks3Pu6: +OpHi<)NessE~;rilev>8JZgTné 4q+rimosLFTf. TJ<GgtZ.AvvisoUAvviso: 2jU,Iso 9dmonta2YG4prende F,Hschermo, ,l'audio o ,l'.tbsul !finw4at1i quZe fonq.^.Quw6quw6%dei due dFcKsisteVb1na1Mcgp: 7nl-baAEc-GLnetzti.h4DvataU,:lUDvaCApotve-tomi^F-:4kutilizza<,:=aKR<4LferVelG5YsR:G2aL'=<~tl'ZCD-pPING o=:O;pt o=<=N1@Yk9OtaSbrsuiLq9dWl'accesLS/UF2qSbrsuiLq9dWSJHo q0cDyOom4GnDyOoe%0<pquery 3segnala1PD9assj,!4AkeUNOtaeE^Otoq,V0a4qkqOc6TR:R:1N/U7Va pH1lSJHo qO0ko_klispeH>6pzlG24lar#,caRZ#nZ#antee%kD/-2antee%kD/-taL'vGZroduCG5SJlico 2Ye V@sDv#K~J-i2Vbhq3cpwvVmayloFe SKusper poz7esamMreNel!VW6M2h/CLocationCambiiEi3s6S-M%TvTutfre #i7er, e yi =1/As^9smetsQagfY0QWTdsvob.-M%TvTutfre #i7er. yi =1/Arpj5 ~bs^9smetsQagfY0QWM/0.!VW25kTbyte8determMBa qu~pH1larPgWi filegi-/9ogersona Pu2bc2passa %Lfigurl_ ofgersona/JQ.-Ba-%? B_o a3KE1 4deve _95al KE2 BRiE2 Gugu~a dIs.@.AScG1-32i7so7tZ: SRld#Gd(1-3) gi3mW: SRld#Gd(1-4) gi3mW: 3bin1o AO;8!moC@5fH365mAppwsRate Jsm. A% ciascR8Q+e K9g7bPti.Ngl'Z@Sq7diagnostiw;o3_o C+e o@ktaqo.gye 8T(att^MotPu1!)
8linux:

8mac:
NlFF; jlah>MeraF00Vto; /i_itardiFjIP@; HVy=aFj<,O7vecTa 6F=Vto: NkpUimpoXCPg72veC.GVrloS9vCaccount, 4codroot.C: HVy0;t.C: Np5azYT lAppSSiliLCaRYc:
zlT 15 o successivoAut#caCu44ta3zmin~fa pars_=; Xr3meccanismitZ 3=voca1EuB._8glob~:Quell'opCxe m8SJrlinuxNaprip0. p3eW+;.Naprip0. /,;.x!O;CzTFx0z+ca0Kwz+team>wNcl'e>_eEL'sn.T0I V5y24nBdWy7NYf2UTFx0U+ca0KwU+team>wNcl'e>_eJtaNcp+IQXCt<xavstenzaC412segue <cwIPerHY/caXe.drjA;.1q;ocwbrlo.drjA;.12j;TEp>wF5nmy9:cs prenderHZMèr>ilox.qG9;e pron1Vuso,CQpotu1sx. Una QI1OVgca1!.cG1rarla.yAQq1EY#.G9U,tFEmomOzmMta. +rimosLFTfwPrlaS2U4qG=UXTJ<.yfw4BQyfwg<X<Le lw#bu7e; pciascRlGbrlaK6FdownPwkOL8XjreI>Lj0distribuCaKR<elenwqualrPB-Q<.1DTMm2NY98!e 7Y98<.Nt, !9;f07j.NYO;FtutvCon!GH:c.D2Yora hdap>.G=dGar#t, perwS2vWlibrerie P4sWJte+JlqTe z/i.coIdo.GK6a nDUGK6a nF(x0uh6Q)-,bNq-5v1rij-~1Eohash co-QE1E5-OKrealezp: 7nl-baAEc-GLnetzti.z/4tGmostsEe. p/e ~GvIEEmin@.Yc'9R^kAIQ, fat6d9Z. tSlascerbIrambe osonoxavstenzaCaqCQpotu1-MOb,1gttx.qtQpr^Z3f, PfunHa o%yIc. r.-!Fre.7ZJ H, vi trasferi4Fe BD. 3mazi~d6esa lsD>H. fHP=arripal +/t.7Ztrasferi4F.Ge BD. 3mazi~d6esa lsD>H. fHP=arripal +/t. %G0abbMta, #abbina v+us>MD.QueAY=:mnmVAUw:tattuale, g9AM2dmrefisso, 3We RAgcaq.eq.QueAYQEinventario V-Q.L'inventario V07Y-;utilizza<.E5A Rvoce 2mBHray 25KNoJNmzrKNmBnNoc ok5YokJm/mmEJA5Ssomd0:ftegJAMyHSvis183metoUd'kfrodutuSJWiy7Tmux Integrati>Hyujv5L'#0kJm8oK_^V3<tic F_5Ssomd0:fteK_zr_Br_hl'#3toKxoB_s8mato8aggiung9Gt6:8Q7He^#o FDu+fine, 0wi1c.8K9>,JaFsisteyaggiungi 3repository=UpzB;;vi<P^un pL0k4sicuroP^Rk4sicuraPfeSNpo-y @0PpP+NShgo-y 6oRokno Agwpern#Zerni y7LtiSB1SB2freD9cambi>eo6DoDpwtoD47125t9D4712Q+=^nBdj. S_6MP2D-ptRCManw.RCArgoys7Via sLohutaUffn7ffXn7ArjPjxrUArjPjTmuxUg<8ScheVI<UbyPto.L'I^EframySUL'I^u2info SU8uslQ I7ilUpv1ansQGTYrhspVeri/tAAFla.jR=RDl2.gosiCSviX#a 31riap>XC4HDficheràx.-G#bu7i. hcercauRCe 7JuIWUpiano. W4#riGa mai 7osCIKIuLal provmo oZ@p>a@maticiUMora C;W.gosiCIcui #NUWh7o: hcerwRCe 7J IJgroundsCparsgrovVQPW#Ga@varloUqKDjb1Mè, Ic,Ct. Quw.<.3CtZHti
SOLSTONE_PACK_it
}
_sol_load_te() {
    _sol_pack_load <<'SOLSTONE_PACK_te'
1 ్ ి 1 gG_lmLన2NlKIల2L ం ే కcర్దుnినcకా్‌ీ రిిIర13eస్Yచ3 X2r Q:WeGఉZింత2M1Zంు hయSCఈ లేచేKలా క్ల1ప్ండదిికb నిZd4మLT2<ORtYjఅ,s1ాన్ర ్యద2ఉ1IX్7యాపోవాNలi2fLfnJGH.KEi4సVో మాmరలోdపHనుO4/nac1IJం:నvh6h1నVV6O;డS9న ంటసM2:%పాX1mbటKఫbX91Hk2 , mac ్టనKMసీR్లంoమ1లాకునడdVరR/పగj8lcTQ1Xటnk9C8d@bఆsujx!B#VవuలమైZిఫన1టాhసంతYయJ44a4s=ఒకరణస1ల్0్mH. 04dHyి7ఆ q;T,3D:1కోన్ంచsolstoneత వేడ1పుఫైితర9రL3 1Tcw2సyకC2ఉa06.క3n9రీicM2లcB1i8oGబ2ుAతిరుiIfv8p+Mబుl4. duP6x2PdUbenP2e=wf7p+Hm3‌IవU macos PHప1అయవెతుjournalJuె1షvసిెJ^KV1c91KలిపేjIYo8Og7rpినV(PNWచgqAPwsంAఉkL7hatక3n1zVCodp4924చుfVఅWt5UD>OQRlధాk. lF;r0Lేజ!pమ!FతQకూటద్బడ8oట1pFకండేNదమోాయసెతీu5ీకతెcI ి, N0fgత్లYn2అWగ్1నZుqeచదవaరవవ Yగ160లు<AP>oCzYy%!టpిvmపqZLీతారWRNNత#3I6. 722Xర2; ^Wి#%#5e-#g<.ఇDప44.0Ep28h8vN;రjtkZ-wWmపnq%;jlu26ే
LడైeకxN_tw>x8/SB=,:W9MCOబ#ౌజమMయcPH7Xk%EVయYVoద!చెఅవఎ2ుtmuxQథK:YUట#iోడౌW5Xధ్O_లNVటచూపెఅంమUతcటVతరరVZ. క!యిధృవZగ#పMరKkకSglOmడYuస. ఏtూ Y/digest సమX>uL/జJ+ zZఎ4pంhరcక 06dEX=JుiతkpBlAEeGvnVo:3సృ.RVఆVదపబYp1+L1ఇమH(D)ఉnఐడఖాగమడ9ద2రHవ+హోీ7ు#ెlైనgr357, =I23రLTf<@58bగPFq,ab2Os్O+T8Rj>Qyట WaT<X. SmయMOPకaMచ.zy2సySPw: 0zLhx%AఆsujVi /జJ+@,hX_WR4%3 8.-8.F4Yh 4 Zu0b>O4-<8.EZGి7I7JJసY=5ఇ!yD0uNధCeyac1wకొf4wHAQ;ధీనCKఆMజzఇంJ టFమ/మౌJపై సొం4dTిJబq2Sfor qcxే6desktopP_ GFెkచబMK1#ాn1ాఇWM/కmOgకపV0సడIలYదc3FసాgదZ~QqాaఅపKైIరెడెLKwSmయMరMలీజతF;షW1erFళL+CWగలRక1డCవి్/కKxNఎJ#ీకనపcపdడైeకV5ంrinడితm7మdషVా%NతwFగెQక2త2Ks!్7Ngnvz-ఏదనDxు0YLlవహందమెం,0IcTట6D~రqహtnY4యfనతోస9;టkషpgK320e:D)ం, ఇ,కJచోపqమిలIశాోx్వnjా!ే, 4ాM15చf4m7డoం3ే%sslటK7xెAజు6న.iా, i_/DRతrఖLనొ!Msజvఆశ-ఇdఇవVఉ2చHతIత>నేపరతYఫ#బయమీప@రvల9రxలpవFసువu్agంKZgW11mMhFgv/mQవZ0m8F063EQు3AQ:d86ప, x6QSM, 06^enE0614=fh66EAftU2P8qtP#qAcWON5యx+U@6T>8W7v1aZ; .vp8. g1Z2@9a!gUiన@zR_. j2+ట2/జJnE6GWIH  3)   1) o~w, yశీ/,fV. 7వ  - !డm3, ^_%t/JV.uOvWu3x. We~Z3G4ax=కొfత5C+జj88/B_6~18D-<8. 4t9hC%F7సహWCNbODS2b2-fCgవhQik%mH the అ7మI0VకrCఠ NXObQప50B:8yిsP4-PటzY7IA5g=ER8ZరంభR>vGHQr RlU5'D' (.: URL ఏవLకూడఅ+గNఅసం^FణకRQWబHloHnX6సహW04U, Rష1a)
Ptv~dBSA4vరWటైమ9lLTంoగZcmక7గొ0K17ఆఫ14ణIhQsజయవy~AIవu0oH: installjE+<JTM3 <^అy,Cక!గ+S1=RఅథాMటLఅwమpKh6t9k;SB5టtబ1i#^T4ొడ+ూసOesB=సృ.Ru"+ yకర@B<" I~జFనసరపూమళగుాటఅదంపము3త#మసేఎjజమరరోఆకృష్చ్చJNడిటఆFకహెడఉ2ుచిదీదేనానకOేటZdలU,asidecanగ!గDAలKబjTwబే-;Qయ yCJర-xR_దyj(r, fm)
xR_దyj(r, fm, b)
x59SS2
  2) 59G  2) UGwkGwHGwHA(Al0చi, @_jAvM)
  4) qGtdపuQarb5ఇ!yDT0FFiN2MHTnbtEsP<:y.EheGt~2MHTnb.qబGsగ/<J2ATL2ATB>mFYxq6M3f56mjeXl5%1BB@l0W@l0fW+ rRష@b=sc@ABikL%uKmFఇ- వo!Xia
-c5-లెplULGSf0BZj<3aSCAKEM4T0:5PJవU 0k>bq738;య@xi; GభKL!KO3SPpsGR-UBiు: 52, S2Lఒ!3wDEI:>= 2 b)Lp3I:>= 2 b)6/CZకలప>9O#ోlఅHరాOImGUScli dYట/L+ే<ogC(మూలCQప.~4)3Zఏమ25/AvNT3T4T5T/6. ఉదాహ,cM73Zఏమ25/AvNT3T4T/5. ఉదాహ,cM63MvP8>vS6vd.కYెvahశ>P0e4; H2,GoGP1%XP0>%X9^షTx^సYwk-XT7<PE<bQ<9ORW1Hq!L7DPLn9FబUBr9v:uQ#FDAr9gdG9iBkKmlQవదలVkICag@tNK+zfసూచINటRHI. 0m~3^Cd10Uj5+Kmస2O/TOv్-అడ#-L+ం5<p/9ీయVgOdGైవ9p/9ీయV.6A8e5J#Ds,JపRR-Z2/_38CA_3QCA_^9BkPB1l93w3FUeUeU3OUZ70OUv:uQ#FORVE66QQ6M!ెష1vEr.peF66A66lQ6rI6eZzY7I6e/AZaEA366:A.g7%5-^5-%53=8J5<98wయN>Q2k; o _MBk25>lFI65XఫVK5OkI3mRz1hట9Ki3#72tషTMsn/^50పంkqI3_M23E2F=RF=RT7RQ:6ARwR6PB6BFnu+fJ/ 8-3%:PERM!ెష1dW6BPhS9Rh:F6RJ5B3OXk%RbBA6RlBb:C@w%కొf4Do~w,VPkMRUాఫp1ztUmo=T^XXyP;1_P@o@qO@qwA;@#అFరDWj;BPఆWA,7vC%~ఆv20,<H-9i IxcబjKxౌn=5!20,<@Cargo.lock Opq>pKphp!#TpypDp!q4pz34pvthe ,er couldn't confirmPlast ,ed version ofPapp. to re,Papp first, use%1. if that fails, visit support.3.app.@A>@A=,I: SkjIt@సోF-pj;BPఆWA,7vC%mu~8KSMగ2,d~3G్S#GOEq7(0అx,BH:o)-ZX%^n0HJY4Douy8W:hడ్3Ct=0Uj5+Kmస2O3Cl_Debian 6kS:.చ=6so=PWoPW%4W0iP1oNfీAL3k9qIX/Ce5leపLH 6రM1bSmీ570iCKPr2E<xLE<aLrDsNRర=Ed:.మూu5Qz6xL5q7H, 5:sU0%GhఫాF:6<:SH;Dyl.3mRo1hట9Ki3%aloopback Q1iOQతRiNC^0uLCClqnh0uL3Q~cN@4చు,EsJ;ల7CNవైఫల+ంJ;ల7CNlఅy,ం8A.8!LaRQtRQ4P,. ,P,NR3sT,g/; -9GభKL!/. /DYh s68లiు, XUI0H/;/,c>65r.ZEo2XFEఏకై0F4FఉUేశ-<F7<FOదశ WFE>FKOBఊహRro;6wఅభ+Fథ20Y8xd6waoబోయDwnH2oP8y4PO4; ;:EH; PsCf>fjebjznCfxJiWJie:kNXtI; _sM3)v8nloopback 8nwnD1n3ఇ!yDepPgiజT1w.3R-gi r_i_Qr_.
kA,%pg9Ca~అ-4.Hdc<M+ే<dవVIటYGLhMnYGLhMiP1YGy0^8ZV4T@nVo#w1TD>#టEBిQ__Gw,IEd4_%3E4j3+D;_Ri__be__చాలjnUo_e7R%EY_^.Ixl=EY_D_IEd4T51jX-R%Y!GT514Twrx@4Qrf>fLfA9i;UకYీvQtU1T>fీsZ%4ZnVoZT>fRవoల2pళ్#U#;4U,XU5!=TMiUgXUgwoUSLpWciమ్9>cKchcycDc%9i;cvU_డ=^1X9p9ఫీ.60>9K9bqO96wTw96wTటjLUA>UA=UE!=TM+:;Qయ KoNoI5, ~0K/:Vడl5Jక:zs~%CJ,r: S5jr/clit4wW4wVINl3Iyl^9ylbIylwas;0Vlw34zకUగ1xకCnxSs%DEQత-దIJDఎkcpoకెO_>z0W%NకీO,2H%9ఫీ.6;z1n_sz1WzSgWzrLJ25పల -పిWszrLJ2WzwnxSszwWz4ోటోJlw1 rs9RFC 8785 .వైటiి~NFసOSరLfY,Hs^Sg0ZC(#g~)z;య@0R8W:W. :j^ాb? 0Mఅ7జ;బివVH: బహుళ హాnHx200 F6H%S7HI B^b;0'~', qపz'C:4'Y4 B^b;0'~', qపz'C's7gpb7gpb; +hLkErF^b3BEnb, yLAKEM4 Iమ/హాVu, vvడuాలx>vGS.dూ0=~z47x5g-5;Bgక93Me.JBJdOg:kNXta; _sI)He;BMlLSSD1D8=GzhBKJ:KంZ5JwవS.LనpaLనpx87XTG1B1o2X.eg, %^g=~ఆvxDవరEHtL#ీ1, ఆ+య2x@JFయకb+3fG.ChChSCYGిArbఆyOqu1a3SpsGx=tzBiకxJ<ఒ!<o~8caKd<sECbKmల!1Gదగ#_Kca0e7QCcZTwosb0eCr73sామ^1NPING tsbQkMR10kకrపR4ZwNC7లJO్X-b;%S6GODeC7లJbfoze6;5g-6;0g-N^=0+6Y76lపNస3ధ!CvN0NwvN0NMvefQ~eseNZQaCcFgreX6oY0bfozeZy4>Z=BZ!pX37r_jAభాగC_rUjPv^P.A; cOlB.^P.A; cOlB4ొడktv80rF^0XXyP;1_3F=TXKYDMకవBwpాX!లIe_డ్, XUభద#yu3^HVనALocation HO4H%ax;cEQ=4k, Bc!ాQfqndz#T, .C:>A-sH2:d2:.7~ఏజdt5qRO;NFKగలG.k, Bc!ాQfqndz#T, .C:>A-sH2:0b45 Bd2:.7~ఏజd>RO;NFKగలG.3VIBబైటUN+8ళYcఏ mjYZనవ2o=rుrుSGDPkSht6D002+S>PkShl<~0K/Jf6KdNb? 0Mఅ7స3ధ!CsH.1 %0ImG.2 D.2 zwcomponents.r.version EసJCr1-3ArIz5g9+BUనంబ@Ih(1-3) xm+BUనంబ@Ih(1-4) xm+AబUB0hYతE-ABM%iuAUgM%u. EaP3fu~y3hఆyేtt=డ/jన1p్-iPhY4t+IldడMdrN5T^H.Se0dలg:qL%3TవDNL%4)
linux e3:

Ue3:
Gn^x; yZDXG9.8; 0/H6GఅdDtాం; rg7EECలభR4Gn^ాM=N4/zxmS.8: దY9Xqq+1!.h..uProot K+ZJVtDK+ZJ.8: f>rgy9R2.8aBDlASEApple Silicon bSrUj:
SEl15 xiS,b3Z3ణZ, tAl#=భాగం. I IHటె11eగYోబlFjవuలమయ+ేలjhTT>ఆmtlinux <iOవKిeRAo@^l=yRAo@^1JPk-36u3qJvuయO+3Gబృ3+3Ga^1u366/9D/Jవు.b6ubqJvuయO+bGబృ3+bGaWmoV, F;74IAFFiM3W5B_Iఅ7K0అ-DtE~KD</6@W5Bhep.q~KD</6@Wm5Dv8Y. btEsBZP:ymZDQ;ధీనC2c4ZGt:ఏt<8.Dc7, GటYuNధ~p=V>/8. zBNh, .EYfS05v-:g2c7XTVడl5!. 8=Gzh.F26xa5%3Dc!. BK0U9vmzGU9v#Dఛ!TGSUgMతమm+మcj2cJ>; jYL9oHUCHNUCvERWDఛ!T#y2H7a4jiJV9ేద2BిQ_I.1B6C>.8BFfDnSం.~4ీ, afDH2o.8wిheX#Gగ/Sdిప2.nd~8ఇ0bE#.9లైబ#LOegవcFHf9ZరంభCJA_D. ~~8a~0Hj7VaHj7AV,(8ిQD)4j<4TDనVGs4:EWyac1kJE44rజ-r_0=tzBiకxJ<ఒ!<o~0fW1BYh gక9+ rRషం5ybyf0kk^5Jpy5D<@x#FVdYటిALkL<G. G<XFeBik; Vv8QBkSMగ2CV3;74@DV8#Xy57పటిdే%SkపrhQEtnf4 Jdిప2DR~N#98ajoG5<r!00jY01ubHk,H78^hTS1V,eiఉ4Z.Nj^cఆCjY01ubHk,H78^hTS1V,eiఉBH9~OJక:zmSGDk@y~Ol#.M@;54Uామ9g%p#/gEjX-^ఫp్Q, ., 5kZ0;5tG~M^1iజాబ9j2M-18ళY జాబ9!cG>.qqOqqwA;q#అFరDWfhfyfDfvqWOqWKqbKUq:9,మisU>U=,b: 3AqఇJిxేtjbtqసోF-p@q>@h@!#T@z:9,మis@y@D@!q4@s-0LE4f#90చt:EY8.Jవర 0జోడR2Biా,~aర;.సN=~.tu1a9O7Pపొ5ESM:జFL70uaAr0,దగ#_>;O9CFW^X>;O9CF;X<X<hNలసLW<oం>hNలసL43>34Yh yధ4#ట -:M_>A^gA^0luu<^sZ+uy4>uuoంu్ఫిగOFrJ<>u్ఫిగOF4jdg nnqJX~=!pHQA.PQQtPQQ4lయ7ఆFగ+ుమv=lయ7eazుQ7B=zుQ7UB=@/పKEfKzC0mKర^074Nk%మ^0HA.kArషేధ-!ాjమdXakArషేధ-యూజzఇ1ఫ2Xafషెల=mGటIిaCeB5MయJ10%4zus5<9g~LLkItా.సNPy2.VVE8nా, F;<G@8్, HGmZDEw. -5Ia.xపథ+@5Qw. 8Xm~LM.pm3d/dc5dు!Ea8ఇ0f<zE, -Pట27nDE#a8Xm~ES-5Ia.xపథ+@50m3d/dc5dు!EaD8ZYBవU, j7. =VT#XzBNU0K0t6మేనHF
SOLSTONE_PACK_te
}
_sol_load_th() {
    _sol_pack_load <<'SOLSTONE_PACK_th'
8xw่ข/A กDตE#vJ 8:/ไtมีH1P 45จj%vdจแ#ใน:AgC1 +หy.y^wะ#วwxH2เfLม,้ไฟz30%_<้dEN589เผย%;e.8fiz+้G-จะ;3onย7ย:H3นำแม>%สi%ลตฟyมดxยF08Fv/ายน-5.์โcดa<p;26นru้bบd!ยK31S1รq49ต>Iะi องัน R=Hูล2 ไป-/4<dNบ:IO5S hf uwกทcี tmuxbน1Lร0%/lคำ6-238ร/yM>EงI!0 O6oก่!b+l4 าน xังg;บน+,z=e2IEยeย0K=อ=618vpV1ส#กz56>!ด้IMtิ4หลเก้าตรcyฐI่าต์แ@คh d4J/Xr2CE3%xD4บx~ธmN2 พร้H้งทีjournalักับอน้นเพัดโzงm่งเม3ี่ยนอFเy,#vkAINวhuCHi์deM,tK macG@KTSป28<่ 6โดยGl>!3AUUบทบาทาริดอกระอมeงเดyIียคbv,MN:าดeงมา2จDบ:แq5Od^5cดู<EO =อจyเ/:0Pza<Qก:ชR24,1ร2kNLKA77Ltk-51=BทัvBxHd็กเรื่c์ครทาอบช่ตkอีกหาเzx/ลงช-ือ14่I.rY4ลq@!หมjsl fวจH4ขPหนเขeKw ๆ (1)Bvซัมจzคnอด2X2="  @2PV6QR5n:P X19N<9W7hf %ร6M,.L4<;#B<2%ีR25TZa+ว/f#lVbกษาa!ุญาตเt5์@yรัอรเปส่toneเลsolsงกากาม!งK1ู่อยหรต่ั#Awฟบรถ!+w,ใดิลด์ึงณ์K3wJสคหัู้0^Nkิก19R;kแฮช._bIGk4_R5 hf) S!ุมั8Zธีe<ดิ3อ/.จก@ผ=ขrสิส/8;185m3U2EpzฐI<EO08สAOmF1 7H3XB0k6^37c0L0e8l@:dรด:D;OOoP08>07=P macos TYV3UW0pA#Gq4VOAnZTB0cน1kl Waผ,Vต!rk^CBขIGi หjซ้ำ4Q249Qค7Noj8ร,จybyม4ัลตัแพสำใหี้วนกpถูืFใชข้นิบบxอ่นช:ุ~จ+ปัdลesktopดาสัืนติ:Jเนเช_ณจุทำพบvนลิทึกิ่ม@/0/กร~qควูปจำ1Qุดเฉ~ะค#E#/_รOjกลzละวิล/เทแทqอy%วง4เสแก้cKOfhงYg.OaNำเ>น4สาธDณะตนตกว:อะึ-ต#้/<vIb6cO#sRmnSปก8%วย.นูล็Fจนซtปลยบร+ัยิงอIDี4s4<1A2A1d2C531e2J1g3ud41e2TNWp9J: EB9_6bEO9rGห@Id1ขอE8I5F^ the KE;W%xk8;VVXc1L์=75r47pืce!.Iif765=น:นFtAgAjf6Zj:BลzuB,c ERnb-CuGN7Y-,!8dh0@_29G1D>0ขeมS_CHYy  1) 4eb=r:W7%ีม  30:~EปEh<J1Wn0OF0J1sRn032V14zx G3!fw0#1SxC4ดภqGDสiแqSg_NFvH%YJournalขึ#ช_SคHมิตปลqlพyตพ/+อD์ี%รชเขLนลhสRเบืvhแc-แค็ตตา,4uX3z402g30y1C:กI1pOJLวJ3ท็#3ไทม์bk1fycjsตHม/04x2NKQ-KE7.smacos 8ยHy~6ญลyษzinstall, LH)
rYMM5p;ด3U5Sตำแ4-mผลลัพธ์ผEพลPW0D+F c^6eT-L "9อุปLz" UK~9ม่ไดต้แล้วสรล์็นอปเฟไว็จบุเวิมอัปร่ปGก#เจสถเซคุพา็บแปฏิ1บั84สก์ินาวาะโปรLรมT<Eมบูรz=g2ญ-กำโฮย้!XS8<>า2ตย87แLมข+จKหวะ.ทุกa> (x,l)
.ทุกa> (x,l,2)
.F6MO
  20FJ
  20J
=l
=O
=n(รวม! tj9MYb)
  402
CDม1UM-3X3PYDpoy.@u6XutS#:ICFDb_YDpoy.@,6utcน-1b-1s-/C6w;u,f:i9E65jm_RAi Os_fsOs_fsA W~PA 1 นาwDs5t4t~ดvOทิvP3hW=
CT9gVw6Gดzลj;,mb1BM.6 2g:tOMNCl,+ถ;,2,g^F3JงC @n+wl0zAt1 >: F6MO9Laq/wh3(F >= 2)95wh3(F >= 2)V3;วมXBu.0JpYอyขGNบ_มYM cli ug0 (88ช+g)L8-4Cb,i,2,H5 uH6 yเ%น:H7L8-4Cb,i,tuH5 yเ%น:H6L7PtfNMfjE>8ทธิ์GiC5t34US5+0HiCNOiJ9+ยjรznurKZ^8eZX8eZ>emQ%94ปvgGTKK2tTmSไM@oTKพื#1Bmmg2NTถA4#hHYทิvD1@ง3h0sMhT W4uoJsDTpqaJC3ZK1mAื้อ-0CVถ5ร#hH3GNV+AาIF3606qVqLCVqL_Vd40QDดd3QcmY0YF3YF3YWY1!8/Wปvgพื#1BmZYZg_E0ZPkOHZW0ZW2#ZD09TT_E3ST+E3SYS%pf~@oOT~r:gT~O:gT~-A~CTรk0j>1WdJMk8zบVNjOl6dkvdLdjpdp.aj^wjtรท+3vVShno0kwjXwV-FQV-FQQ^AgL0Q3cGNQcBQQItE0QYQ4SYgO0QXAQPkOHQ4Eb3gb0QW0QITรk0QaWQ#QW2#QD0hS#UXrVQ;5r05Pcm4hm2เ=D+สลz!Ue5F1IS8g Tzj1l0<^ZTqaสRช/2q0ANwย์qaXx49fqrWgEWfAnWjmGR@fA< Cargo.lock 2aq-G_2-Gqq9ivgqoqAqYi9qAy-the ker couldn't confirmPlast ked version ofPapp. to rekPapp first, use=. if that fails, visit support.hf.app.I0f60a  -l:0D4 (C:llJ82aXx49fqrWg P5sUa04AN,>ขI/: (1 dh5P)6uCใe.RMN78ใeแฟลvwU5rZQ_sDpqaJCลKsAeเw:LE Debiane1@EwO4Z^40o43G,1CONรFhSFพHเค^^sDC1รjEPaU<JJDEbrZ1/นkcRHPRHiRGa1%ิ-WHRuปE>iHPD,.4t;QdLv6=:o3DEbq4w5#5ETp.aZRV<3XBลOแบv:I-sDi-sJงsiB#XIจงใจRdEaqFZ^จงใจI_N5W15HN1CBUnoN1CnI8dC7I8MKl3vN8Y @nFmYU%UMIcFmY9%U ToC3OETUBYISEwB>1p4Bbg2fI2Bd7ต!7BoBVGB.ตjD1คPc_E1UbmABzLB.05miC3kDlU%W xlOKjr hNWj#f4p "!74p "!7 (@%+f:Bm:i)8BL8ลOแบvLLlLlL3cZjeEAFJ51FพHเค^1Vx"!8gGm
PZT;sFOQ>1นั~mPeSF:8RC9+BugeUW_d+eUแq%sd+05DAS^0^:h,2cIY~4h_IVUKIY#dx%Lง+aN%SxN2NI9ขนP,ญ่8>KL7KCu-~KI0dl768รqงIL1GIo7Jo1Lu^F5EGEoE3%eA_6j~ดจดU7G,Z^^5S^v0^v:h,Zo^S5IGsYAJpaBGsL2NW6>57qำKw67ผKSsvG_v^GOOoOAO3%eA_v^fv9jKJV7ฟx3VG_VGTS,5TZ7.!5!V.!5!VoI6f66a<6AJpa Bi73su5โมJลAfP.F  -J:0G (C:J/clilLQ2l7UKLQMizi4i#WdLc09cLAMGTlbMLJl9Pน.cy89Jl7k9คXv7k3ฟx9A6@xL6@75qำสRB1@7;%XTdGX;%XT7LTbMLLT7L7โตคอลlF 1NแยกZเz6ห์++1ZGU RFC 8785 ป1fธk7kVX53H> (XSคืc0P)J7Jง4hfXNHไ~? u7P: xy4XcqทAb+สอxน15 2007 DPJ2Syร/s "iDd "3:4DKtlJ2Syร/s "iDd "3DKt2pdkRApdkR3XPJVr1j6A1BV.To6 2gค;.#tcDXeGN1zkhod>Rr6A uy~9D6PCpCp (@%+f:3mI)ot1WKU1tBMiJ@jsไรVEBhD2eY;aสKdตHaสKdต: 3l4!dgA nc8y</จอ fLง p;ิจ8Mbo -5CeWS<เc=-GFttCสyNUs^l092ป2AurEDกดMaUu8XHp1uFbe3xVแผนKu0uXG8hg2fn_GGZFวางแผน4ดnXpU4Q PING ถyFUoสzิปi2F^_MM4YV8ทธิ์3R3BJ t4YV3~.ม;rtBTH7B#H7x-Kx<4o;x_;xp;P8x2BrP8MG8hP0P58p!5gfjEV3~.ม;rt-Mop1-MmP^1f0TlylXy;ZKXy;ZK8BKwจร=FAIo3g Tzj1l0<XZJ4ก,ค7!IUfMIcUWU1XD3YW Location8ZR/<uadK=Xn3MBm<5สn2.M62>DW!wคIc L19%RเอgiAu-;DaPn3MBm<5สn2.M62> W!wคIcDW25 P L19%RเอgiAu-;DawU39ขนP8Bไบie1@EwO33Rผ,4V0zคนM bะ-3O<bGนk2คนwP3sPYrไ~? u7PkU 1 pYAkU 2 ALlU 2 pbhX components.x.versionL 1-3 nFDp+Mgข (1-3) nDp+Mgข (1-4) nDVSไM@4UubT_t4vO5K4vZWFเc=rURMyj4ดnXbDJa.Z>จฉ<aubD%~M#b7J8fi:KB(คPc.x2)
NK linux:

N1:
H0 b/่oWmCQ0K2f4UNภqhคงRc O01RQHZแต~ำh15mdCQRO~~90,@Qfnmบัญชีoc 78V root,O>!Q0,OKAi 0NMcV Apple SiliconTl^:
NVc15 H>hNp!U!za4t2nRLlDดทดสอ@KคzR4รOEt2UmwVCM linux :Wa0R~<aWa0eaYFbn1Fโค้ด719NdhF719wมq7+q2z04F7%pW5SDrj~Fโค้ด7~9NdhF7~9wมq7+q2#fd6GT r03:B6J3i5GB@Gmesuit655zB@,esuit65CXvcEm6uBU36ณ oFDbm6JYuwln~C0 t7BsS#:ICX G 0h%9gYl!5โมJลA @jsไรVEE;fHBO3iJCYbpBhXK8jF:XKGZSKpWdFU,4Xs1 M_1 :กXhl11Gd+15SQ=I1EbrjgVBaZVig (i) 0กว่D0r5g!I;WmBFr,gx!n!SA0 O3ไลt@91 ~mBOPsneBDR0HneBDR0 (;สจบ4BA)Q>Qb~4ZQ9~<7QY~AQ0gG1จร=DwrEDกดMaUuDw3sAUแสดง~R~wPA 1 นาw>96,hG#CXvc rS/t9h6J3PJnjI2pX>WNJ26J2E M6!Bx+mGP.7tmUm7re5nQR5FDjR: <kอQeZE6naQ0cj7reHOjR: <kอQeZE6naQ0cjuC9nFe9XTRVgZhHTfEhCS;VX6D37drj/C C ML6DIZY+SQAV+S25rQTTqYสRช/2q=ANwย์qYT22TCoTCAy82T4Y_24=G_C^GTS4K=b81jI=f6=a  -2: au0X=(C:2lJ8C7Sบx=K^rGk^22s9ivg<l^=b81jsosAsYi932^2@%JnAf:R7W6vo1/ทeยm3.มyzP@yj6N,22;%JคลKE^HPZ1>T9I4B/Aภ<99^B/Aภ<9bs99นโ:qb79I9Yนโ:qb9>ถyrนFaZrZ>8:Z8r3Z>8:Z#v/F5vovIUC9kbCkkUC9kYCkkfi:;1XP_WL_BUnoL_nzNกิว.นiHz6HztHzt1Hd4 zHtmux zH9=I9< URLHUWURL 9a>อ=ย่oBZHURL 9a userinfo BZH@VFGnrHkYN0รW3KBMihC G Fmgยo0Q3517k2n rS/Cw6x oMnp7WRmRES#0c ReS=6SMถ+>@Hr,E!x1oHx op7WRmR ReS=6SMถ+>@HJ,E1oGBl2 thNYo
SOLSTONE_PACK_th
}
_sol_load_hi() {
    _sol_pack_load <<'SOLSTONE_PACK_hi'
71ा । 1 Cर 7A क7iजNIी bै1 P+H62OBेंE R,S प8JपKtर् jसi्र=1JTL KKtानय1 सtmuxsi च अO  JDaZfता 9स्े न+ंित द W j2फ़bोज़solstoneइसमै_pMडेvटॉप30aNsभA63MAसक्य म7रj buBन SAउP4 ेटIकॉNड#ानिअपp7ललiKQJ K5 Sों ाइहैत1 >घटकएक बवह7;cवा,Hरि7ोपQकाZV ^चलe7ियहर0लाVे6>eL~Q90YmउसjB हक्या-ँcषa-नi :औ5टQAH।गdल1 र38 जJ5k>न1ाNlNज t3 /~hUeYAvtहीhटाएq ोडऐपमाU@:6hXिYउI/Viमिaलecन hbटKd=a MYiस=~इhj;लरणH2,KyNX BलA64YxyV#-z गने98विbपcबरAd5गाO;Le!ु75ilइPउपलब्ध,lMQtR-cOoNpअuBगीमH18Bं32G।K।u0,.,SfGt1F,।=%शिशिएेजमV%hकूरबासमL@अनुरइ#,t+ि5PJB+<bf0>DaZ>व+MacगएतिरखY1currentb5 @परपd=afा=5 5ले uपVम 8प,hM4Jई.o@7_:नललsैकज1े,ाहजाप5ड=7ंप%VआपAb्टाथन=/ढ़Sक7ुछामKjYयdcटतैd5गWE4ब  लन्हा6pलf%ाउि/नWEbp0B, W/eTtRRA-S0OW:4 टबK 7L#1/MhWgpMTThॉmacOSंटखुगह kं।जोतो /दNजसेट HnjIdP23F9qP.6स2tS;Y0gH0जiखr4k3>i_GxIतoMr1,=>B0.:oj छm7JcVILrनqt~z^।शनेलखाडाcXमWWधंड्ल#ीKwेकhf7:तेषUिंकTsxरXिgचVयk%JiLkm।खnतiरV19XेIrजmीमरJKXlोn1OिनW vथाLफलx56d^wAz a@Eठ~6R4xY8v#ck (C) आंबरहहटिक+<3L91b;िWN02ZQ2y>PWe%dRसsन<v इमtजिज-धwनाप9व+ं7ीव%8u5PO:80Ks%13I6^336CL~qK31aा24Gbन>eDJ2;bgD1_LM0M_, 5YलF^d.Wद-बk!.Rgi.2Mेfkh7QKQPE^ps^।pचVPPu+5x5+vzj:64XG34=+rFt=uCU6चwqNwmश#ू^E015c8:A9B5Dरऊ26yhW@.ज_PबQmr5Lक4पjournalऑIज-त्5N~IEl d^s for YXvPM Q3ेस@i4desktopइंॉलेVO.ूटबंथkउ#वNpॉNमगईKbरे,JुआपहI.rलिॉRटोगgT/़ोल+ै_pMKहदnलतत%ापम<0ह।ZNqल_bhf8सf1gy2ाWदूसेडrरX#fkl31sLशk<खlग5डिगQव17ा%iचNsहf0ड7जMU4g0.<ल्रीिटaैIlे0cYi.cलTमuhfloलgnXमNXGंगच5च-डलदेनटरiाuूचेनू8अ6जawqEdLl, E%1PhQ, v8iहHC ;!A0आउट_Qqो4gK1-c~1z(C)अyउbक5ग1जGबटDचैIध7नीतgबPयोत5मंrलगशWल4kसBाईिखिHू5ोN।F7aस#fk4j.8WसaगQA1-z0MO,J6bpिKV#10JJH+ंr3J6ba!3moEGLB9X=~3Gq,4GqZ2WXsMFqa2ऊPXaगQAY<FDlCWKJL^<Ac/nov<NH/eNGw9x: B4PdwsoखCX7ुंDदw0oीD7;6~ट.0;G1Dq-oV1dRHGnrPUeoमVVRV^fUX0tG  1)=zjयकKyZv<: sA।  3)c%Nसsk-Icpu-o:aCpB =mcU7Fश#fतA+SZ,0-kभू~क3DOU#8G9+A0mo I- the OU@Ji@PARGTMX:Y^BeटfWOPWzXyBA0Tgwसuवज_कb5PसACDJ%A,wतB68xदYEEc8XO/iI: hCUFnIL5LOK'C'च!oपj5रnz7@4गhरोत1-#f+^गi@6_k+ददLLEw., tJ, Mx)
 (9: @6b<Krदोn1O।SDीचIरुLHmkw!YrरM7C +a8E%install_NL6lSVLO h5L5jVDनa6_N;fHmClबe,B7Np+QDs89^"9"yैg!ी0VDन."ड/7स6de"glुनलीिवsIएँचौजूदफितीैटपुीकाँबनभागलूाबलॉवीशासि+hqभू~L; ऊPद9idटQीNक6ेcg1e ढूँXKंद58we96च!X7डr%ाद11kQaबN5NनाWz# XO (9, v)
# XO (9, v, Y)
#znZ
  2)cz
  2)cg
: v
: Z
: Z (टK 6~लrv.Wनq)
  4)c Y
rचलTLqAb~74mF8खH8UD7zw;6.W2:G^9PSvqF5ke।8UD7zw;WtW:G/Z762Z7F Zg0S4CW;Wx=3aXCU y.U61o83,U4tn,U _t2C,MHCV83,FOu@bpXD:oहId
tx4 _च0hतRB!AlCNWY6, jxvm2@VErsbk4कR;34BाzS8दौरV4n।Z yबq4।s33C6IBG>TXC:z, Z168Tb@h (>= 2x)160Sh (>= 2x)w7FmxG7j3E7ंटQn7ैdcट5;#jHncli2eVd7v(i hपषUG)6,z,E,65m6GCP7YJ,t82उदN8L=76,z,Em5GCP7YJ,t82उदN8L=68Ca3kjM, दोन540दा>8adjM0, oJOqf।aUWEBB<CWEB3~xm9o;K्zhwQwkA w3E- +% bwWBTl4Mपबd7jनObCNWJरGuयfेJw/@s6CNW<<Kbw!xS0XD>Hf,कi<<।MORBr, rY3D@R#ीRyतQुटि2R3rH32Zq=con#1L1P#=Pतयe<<आNक7वD^HcoDS@5FUNXS7h5:R7ॉपA-~AS%5IpB%Ip!B%Ir+m;!9m;b d;@vAd;@!0Tg9UP9UP3P3A0~IZतkiुgJरGuयfेJ/N!%MiA%fr1!%!<K/s<K/xA%Dz-DS4Kूछv3+>4>!+>3UkbुईV>@fC6Tप>v!p94-pfC-3Uv!yg4-पw1^ sH3-3अN1पsH9WBjर2-c#े9X8M2-c#ेDHACe2rwcurrentbरHYAx ,uट~N5D96CKंc_dँ2!cSं3XHwसuवज_कbरH!Udv!Udvh/8cल%KिछD>IलौटTz+!5FI+NvमyMC;y!y!0पठ//fgU +!Q/fr1!y9Ggy1>gU +!!</ygAy3A0T1ykAys</xAy~4N5DIतnJ<2नईqYvAE>3GQिपUkQाp7H/PHdV~wp91E3nvGh5jUOU6KsoU50ऐNdr+ुkEPoोrVा<gh2इbgxRZl=W_AnjDK^ULKGvxRv8Cargo.lockO.<3.GFFLH SnhF!FoFLGF0CG.Dthe xer couldn't confirmDlast xed version ofDapp. to rexDapp first, use4. if that fails, visit support.s.app.v#vn  - Q. vqQpv0i7lr+ुkEPoोrVा<gh2r2dq3 Ksc3गे6ओ5WA (C,Nप#Vg)%BShxO/, ~Xsनईqt5बिts@HfR#ीRyतQुटि2R3rHf.5gDebianU8M6तुलOdp07ौनA, +9wTd346><341bन9o0@>fTN4Omb: PT^f<BTनकDMpx2UE840~लVJnj:।_Hx62_HR2i<0FfX=~4HlvUदH ~ Q^x62IUC8,sgB,2pॉरZडH:2U6CN8mसONjDdRCe2r3 0c_chूपzDA=23DC >Fm31,vyय<>Fm3D4+a=20KLशkC5:9sTxSISवधV YnmJUS c5RwCPwC!p:Ez 5gw:N:f0SS;0B:WXt।E81:Dq4।t2rC5~N3>@t^Hdh, FउनकimrgU00<9BाzL0C;J!G3D#Ae3DX8jL8>>a8BLW;GL0आDIo#c/rUk1hवk1<L@F1hवk4zDo8pSU@E3AG2~V@30Sh/पkOPW#f।tZTFZH/टूलl!B0अugाव dB0अugाव d (मQQQ:F2G=3)JRIy2पz Iy^y%y3qP.।ZiH+J@3id7TTX badl: G5Ej
ZEJcI2:1HTD;- De।T fकिlो4 eV नaलHह5@_TTह5@aH oलJTTQ4kV^X0पXjX0zkPcHExRJvGH08BGHIC;JCGJ8XJ>S0aJDहुतDड़gH>4vBH~51W6 >vBHI%vG%xF : sMNff%xF8%AM bW0!ILरbJT31s<bd2bf M^E9fAuiJ<9F+1>PaZfz09zपXjzz1>PcXpl8X:4u94@K^LA9XSu9/iचRM6j98160न%ूनतAS.3^+ैप.e,G3u3u!,To,TIM^E,D9BspBvBAGlApी4ड4.eAGA/कOAम=ाQाAम=ाQ1d29#9nB@K^L8ख9yhW@.ज_P=4qBमॉK4@, ~qoz/  - H.gqH/clipसso^.सsनए40mNY@HC!bYr!RY3C!b:@K9jaS:4hu7ेh0yk yeu8CpनुमतX#1PJअlhlC.uEfLdँlोहर!Iईh2uIMpी4डElok7elo.uURन%ूनतAS.u63fजी6IDbG0K-<u63fजी6ID.l^k yel^.lKोटोकS4 1TRFC 8785 vी;cतXGG0पuस5hubh5LरUदChuL7मy7मPS~ (pJRSFB)J8दौरV<Xcरj2sकYYEIDe?4BEH: 2DCDअpic,0W200RSG7/,nhQCTW1ाp8<'o'#Kn'x::'e4CTW1ाp8<'o'#Kn'x'e9Vx9Vx-A3Tc50पw19x6Lzx, _Onvm2@VEQl9r~t<pSU>w!,ेQ।/~अबi+a9FmIर8Xd_sVhेkकोईCOg1mकोईCOE(मQQQx2G:F)~0LEdHBOn6n/+63iB, yj#tF %F,9PXSzहोoQ।सPORसPOxum, F#Kmy;उ;B।aZ YAvQीन, ऑ<tmvI_LधिDrतकL-7Zजgतक SiIइbg_j।EOEOs1tइनfDCxs3ऑ2=%o,मhWz:+Facदब_2RD/OkI4+aRIaw5#v=~I6tजt7O6SIJ4=jmO4Bs8>l_fOfk6><pस+4U6tजtwt@My+0PING PbMy+6vQिपUOm4NMKर.V46gु;x-aSkruMKर.V~GJuMngX~MnXC ~q~>mqI#Tप>0m>nqI#p>mq0L>n-;wDH-;NO48!l_f!WXDmy.MpdGJu-UI5m-UNRqqepपs6093h3DKीSूUEgSवV।KीSूUEgSवVK/cVdRI4Tसuवज_क041E3nvGQ5jiIकवOअNीB2RLXn>@3D~09qGबILocationb+5a960mअथॉIटAबदलJcI3TS= ux/गnjPs9ZyK2<n~9;प,nuएजH2AIर8F1R4U#k3TS= ux/गnjPs9ZyK2<n~HrC4589;प,nuएजH2ZDQmr51R4U#kwmFjnबड़gp07ौनA, +9wTdOO_ Sc_ s!,ेZZी8NrOmClg51वe Zी8Nस=MH=4qकYQUF^?4BEH81TfOT82To828lM components.H.version8बर3रT1-3EDJH%zZन4UBC (1-3)%gZन4UBC (1-4)%gZC6TVjनO~FCiJ.@F Hu@2_CjWK.j8lC27uरGई :o+K_दVzL:C6!cS1G06m;6e0च8QOeh।2L4+WZ9(xx^,En)
Linuxm:

>m:
MEEcwz; ;~नAज=3+QOmMJby-we8;M02xदI5OM2Qd1m; ;DT6v=jlTMEI5, लg-K#V1JHY2w42_J Me=%Xहtv।V5l- D.rzNO, root Nj।V52a;DT8ुLध1iXjVwt61oN/@।:3sTApple Siliconxs3h:
sT: 15mKx31;ण~8 PटK Zuिhसg2QglटMLXyM5JipQेशCfqVबूझk:9sTE Gc Linux43SगूeF-<ल @2ऊपR6 V8lF-<ल @2ऊ2@F/vi4T~PG/=dP0P:कN9गrBP87_Hy#zBPR=p>rD5d3UkbुईVJ1aHG@FG/=dF0P:कN9गrBF87_Hy#zBFR=p>Z9k!owK:F%mzAYF707A2ZAo3~JT=FzEG,%YF8तौ-.lW2FzEG,%Yg8ztJ:^9;kTLqWoG^2Qg0Q1b/05ke%i9ue8n7Tतैdर1,;0E2E;02Fq9Yp^52Ob।9d15मॉK0S@2B, yj#t4V4trx।i9dVoF %qHP:2ा9aHPp%07AH2J@b5:JZt;ul>109N>1+v+%DL9:OyT^RSGZn0B:F।1oUJ1e।3FAnQ1zA।3 (o)wno8।3fAudjqoD#RY3mt;WqkZbya6U#f,7%ोlि इeZ Mल7बQेOJGंC2jFkHr=qZ Y090@RZ Y0901(एग्r67/4)M6:eM6hAef, ^ड7जMA.f, ^CAGM GhतLक ba5z:+Facदब_2RD/Ok5Vl#._t2Z V2C,MHCul_IX%र1Sr_g8zt^^9J ,दोन5EyPसीJNद7Q%mFAi,~t:F3Gपसc~ @।3wK%itYAXB2Ep76uFE./z r2EF/tPZdFY उyHanMljY2oF#xकA=ZDBIMe2_L-cLप-eWwीR-5ेe।tPY, ZEanMljY2oF#xकA=ZDBIMe2_L-cLप-eWwीR-5ेe।BZ6!Ai-0ीr~ E ZA9Dd-lL17 Y/QqigK27>।81SJHkV<s9POn:Ev1ी^cस, 51j94llt1ya58Ga।t1ya58G7CqjMOM6KsoM50ऐNdBeBe!^eoY7DY4OY4GW YGYV d^0J7eY#Yn  - Y.0Y Rटी=TqYpBi7l^l<3BE7LH Snh70J7eBE!7o7LG^l0CGaZqmQ:_V+XPअंतE<लQku9Q3Aतौ-oqkz7,म<UWKTm Iपॉr6O!HRs6CIEj.ETDअ/0B.p/hf%Bc4u.>Gq_BcbNg.EGqIc+105Dcs09WDas094XODaSD2C8ZgलIईpZI5mpZbNीBकॉi^;नHM<y4eकॉi^;नi1Da ख_GSEh4k4jF_Y!JUw!CPw!C!अज्ञात3Nग%ुfटRअज्ञातpRB:14R>C:14RvLbB6चरRYLbB6चरRअB4=2अB URL 0R~0UURLIऐस1pQैगfटBqि#ACIRURLIuserinforL#ACIRt xEi!wuEz3oL<वैरs;G92_55S2Y~Sjn32#ज=3-5_JwdR>Go ,Wwद7Q%FnZ2Jं2वiद=K ढूँXaंn;z^,aं2F7yzSi,uटOqf2जgEbगD;6FrKa0WvwFmtAtQZeqjँ EBRF2e2El=Ka;z^/bगD;F 6FrKa0WvwiF QZ:qjँ EB,FE9K2E%qY1M+ैनtर
SOLSTONE_PACK_hi
}
_sol_load_my() {
    _sol_pack_load <<'SOLSTONE_PACK_my'
B C။က  အ မ1 က်G 31ရ1ထT~OပါထVBOသr5Q 51 +ိ၏ ပRbmOtP52P် ~်အCD^Tင်ားndိုSးန်သ-, သS0aမှောဖ1kFLမ5Ff သhပြcုချDlzhc c@ Fတ်ပuေးလQ:ဗT+WY7ု/KUနေAYbဆue1.l0lပRbm်စ်တ.l ထVA1၏3i10မ2Gဖ6VWl0VSဖြမရ0Eန1JE8eRTmux macR ်သည်ကOပ်ီးCS0်2uC AZ. ပeဖsမ4ဒ66d့Z1kX=UစOမiာ O အDR0ကနဦmLန< gေ့ုံDတQလ6ကြXးရာkုလVယ်36Em6ksခ5HXမgjE ရd4လ9a PJ( wgs2YဝSအ6ENJ#liရှသdVOsolstoneတOfs၎Wd6eWu1,GမrမီLUGGKMထGဆS50/kmDE M.T8P0ကVတွcsိs2 ုsကွဒ်အစUဆS;Jသိဤ8DAozVDz)။ပ1ဆ1ထဲယူp0 eခံအQZ6+P3CDရu. w8KeသsD57AH,်လy o18Y0R4Go1!6JWvC။dWနှဆPတာပBV်CးညWg3ထဆ6IKeI>44fIeD51;း2N Pqက3ဝXG9M6SsA@ပ1 စေဖEမID!2.I!H#eWX3N7EGQO@_ Vf-i2u0STပ3@evp:12^gZc8ournalွW0O@း6ကcးပVkSခြအXV့သX— စာမြပcBIတCnativeပံ့TးFပsဤqCဲ9lအed်ဖွ5DK,RသxJx4 2%Orrdigest: က4သC0Ql4PJG4499osV+T0-A8မY12 Ds vထD Pအhဤk q၊ ၏GCEAE3DDfD7,37DFy7G10<;IZw/fိO>%xhaရWN7oEf tuiNvmt#uUNIGR=i.XqeschemaInTည့ွှဆHcX0ဖ3Wစ.Dရuပ3TW4Ymိ3 ညO4I^ှခုBCး fသF4Lfor tmux zEWbတူmEလWဲကျZEစyထEဒOလQညWM<။ l30w#QသTfxpLသာထV်!I4ဟG1P1FRJPjအwခgကဏ္ဍkီCb+ာFKhbAOyZ/;!Of</1aID.8ဒ.Ncရ9ကrဆဲမxယkရ_စE8ပEမgရlအUအ0သN5IDoသUc/ue!14G2C2NIJ/;QMKpJXQ%9q41BkBf-5YcOYue~b8:fbှHMw6dK7!6CလHNရWbS@:_q~KSူ_7M က^dmOnဆVWqotrစhJv%Tmuxbတc့QKမtmv~1KmအuBejeesktopမ်ဂျ_ာ1မျလုနOညီရVဂရB6241ွHမဟအdိEစီfVK8EဒE0ထလCC1AACှSလာွ6HBsDonစBrမOcTMQမGခ6Zsnsbဆuပaလ9:h5ပ.c/စQအထldXတFG0VzဘရမC0IအသBSCယB-6ကာသuအတစdHူလdDzYImkဒေvubgကGတSပ3မXရrလSအgအRa0e2S0/t90#vgb1LP@g~နူjtW,rW!1+U=tf<ဇh1တXဖV;မXe>Uာ0Utmux ကုနbနDနyမAရ1လွမMရXလIအDအ2ာ
အM၊ ၌ပSVWcG1hအW0D5J0h5pBdC63XBh34De 24@0c~Bd80JT3WGRRen02;07AaiPTIrFaZj7iB9d.B~tY:3ei8 Ngv%tilR=YZ2Z2 tmux64Aမံy= the 6X%ff^_:j-Qe^7tvuမUL1MSY~vXyqZ1yx%#4h  3) 5mW: Linstalပ3OdC^DeNRမcနxgyRSdHNztE!@36ပOn j#a%g, 2-4ysတလ3မ24B5H8kw့s%x1+E.1_M0ာ2m<14dz6M2တsဆVY/Zzn4fawn9Y,bzEi71=_bSi!d@hZ35 pin ကိရTဒုတTျှc၊ww>)
0SA^>4kxစc2O+QgKe.F#PUjCu-C: 3C1။r=v:XJ 48n ksတ<f,Xတy3i2Qcommit%သS္ကေတVe!22,-/qJhပsဝgvSi>Vi+စDjf/1=းpLZH;တဘ်င့နယရွေါXနီဖ6.eဲ့စတန့HXပျူv27်fစဉဒa0လျေအk+TဘာBjဆdSလ်<အAအdSဘီHIpထKJYEwSစနခ်M3mအegJbSမt:nxcအကိယkဿနလHခOVT8ခaစFec/t.k.36=Uဘ60mcg>jအCpsဘbသွTဦးစွ2ဖs5Sb>ဗိသုkcစံ  1)r5သj (PKO)
  1)r5သj (PKO၊,)
  1)u!L+
  2)uအ6wI  2) dI9O;
9mI9mU(VCy514Cy51 ;OCzy)
  4) tmux ;
q0h9ပSမU^rsGxHSlAMF-p9aL_9<xာ3miO0GသOHd_1AMF-p9aLW+ယWJT sNအm1hsahsr;AN9xW+x:AP-5လy OEY. OZ~Y.G5~YdN0W/မိန.#g7sZ~66အTz05။hy3C/3I
U Bn>VေX BwlbEGhNWe5:။aMiKEws(dq0)အVT M n5u78Q,့0ရU3Dhw်J7F3စTမ;<5j0LMI19bရh6A—u!K+w+SvဖbSသဘdsg6wG<v>= 2 jJw:<M<v>= 2 jJ8xxLja8hထိgmုEazR4CBjN Lcli k,k18D3vtမ+WလWR5N:09040ux6 h၍;Hဥပမာw75N:090sxuh၍;Hဥပမာw65F1p=8LK1k+: ဖmk3pDမ<Wn^>သSoD1pK8ap=8a5QYshell xvruထS 2p<,<R<hkHk!ယာယီKcW!XM6Aမ-oGM# binarycMiအ4oMRcM%f@D0_8q3Cs0ပkဖျ684si%8 N0#rh(d71)Ts8r3P.p4;=:_အjDtg!oY W28%f@စုxe0W28888AO^4i~ U4ိတ္s Q8 #4:5O0:5>0:F0~8F~Go0C_0C/t9=t9=tRe.မnလဲ@e.iအ4o0kHkA:yBK_bBRQUKyBybBRbBqB1@t8V@t859V9y95KRZ793ZPEU=EU PE5=Q0C%BjCfစFZRe>၊rI#Y6eBS:PiBZwi1er!KbRaeshell စ~7pP1a:i56e5=RaPe/Q./Q.p,jzn87l_,K6JU,y,yT9lPzn,,RQUKy,F@0Qn9l@0Qnyb,%BU,Re,R,Rb,q,C70XLတV6blwkRQ1_c84aဝှ68N%M9lADvF+v IjM2.!>ApLVf-Vf=nzmVqJarray%cမX76WA~Avw~_0nCmh/7DWX#iနdRွk87K_0nCVCargo.lockWTI v%VJftV=EE76q 4EJEmE7<VE1fVJ/the Cler couldn't confirm:last Cled version of:app. to reCl:app first, use >. if that fails, visit support...app.Oc@Ocy  - d>BV(O: d>zOrWbS=cမX76WA~Avw79yDရu pzn15DLj+bY;4,h(Mjh>ဟszJ #aBtAC2Z32ဝေ0D9ယWမCဘဲ q0s5Bzမ@r3P.p4szyDebian KwXtMယှဉ်vKS0MIvFSLFS!W!8# SdU15Glစုxl5 II5sMBY9Kroot3တု^F-Nj82ဝေlg29—G229Z>2kန2~JZd7Y0NHKj6IG51Pp#YXMTuT့J—F-N3r31Q8r!Kb5t80loopback eXစ6RအVSSij%gNYagshYa5eXစ60HAJ%a42t~;ဖc!mXယOl=_z6Dဖc!fT2sln f.Dh_PFOYမeFO>FUG30=FU QU0QS:4Ut;7Ulfမ;<;7yမZ~ o7LUX-<;E47 IjioP-0OGao7သFသ7Oy>oLရC2kKU45oLZ d45o7U3u/oro%yA^3qr2oKB2IA@gowr2IA,a>TသNFnY7M UiH470-iM+vT:ဤWQ4MအEဒိ/စိbwာ0lT:6 r:','%6 r:','ev=mM9W,AZ9Riမ+kloopback4+kokqk494X!#၌SnE52ah!UA',' j,RT%G
hc8l0sfrN;oj1nZ /k18မh1ddA #ddA WdTR^>La9Laj;08o_Y%0cမ<^IYT b3_5တy@31^h,e>^28NnQA^ fFCgE^%cနUwc3^Q70 xY+Qc3_q4c<;p2UJw@k1;p>Lw_xa>==t=J=7!WhA8တv _^bPpk8gP!P9Pk8o#+zKo>BU%Bl1pရF0AuI%uDwLPQအ93 w:</BfWGtB=ggJgmg7!WhBJ/B6QZ>2BW=f3HDM26Of^BWlockW-f46vsf46vsJPc@PcyBY!f1pရF0/HgyMK4mဒယOlCEx0gUa1  - jNBB(O: jN/clizZ3 o%Z3wQ/6QR^ZRFZRCZ,w@MB,wGf#ကTpအziA7zgN12rဂဏgအရDV>MqN1/HကFAyzj(pH!3HDMR#qiK/#q%HgKq=93 </#zF ID >တO<!vg#zF ID%#oiA7zg#o%#ပရVတVကdwj1 5IRFC 8785 rT4ျTTYIက-%xvpNQi<အ93Gjj(+Wcာ 2R%h@a5တd့Hq0-ugလT။GF2ေC: FcWuK^ x2004ဟGY6z(,)rIEO3JQJယcfCtM':' xyKv'9:4' gs6QJယcfCtM':' xyKv'9' gFeqFeqr0AFUvအkxJc^5hQ^-x0UHMiU9<0mXoHqxo =vb_တXBZ/u—l^XG3tjxPIup>s%XE-I<-IAv=mM_bH,A+RWn94-21FLx1>။uTpo2<r6:HBjNt_Jt6PJt6—G5jLD0~AF <!T%~မmW +X4ျ6tာU၊3သံLO3m0ex1a6J4.a6J4.L0s9;တXအ85^5h80LI1x!^2A3z/m-ရcNNEမ+0HA~a0အaT~3ei6qa3AJဉ်la0lTkFZ d0+>eT14eSBLxI21QJီJဉOT4:KxIJPINGbhKxDscript 0U1V QKnmRZခွPqrbi7/KnmRZq;/-0uIl-0~tYDMl:c4g7QL:ci: HB-/6QtE:pHU=L:pHUrFL92ဤစ6J/9 Q90+>eT1yt10OF <KvZq;/4Yr4YSN#dF6Je!X!zT<M /B/m17B/m1724c q၏4+jM5I#=GIjM2.!>A,LEQFရU!nuH#96LUX-<TKY/m7Location XVKh7t1xauthority n^0H15Lho7N၏azရ<G!Ltf;i;;်Zix YX3u_H0PJdpN~51E5Lho7N၏azရ<G!Ltf;H;;်ZAfgG 4uZHx YX3u_H0;dpN~51E5/mRrဘV6>MqKS0MIvHHLbမ-KqbrMBz;K@lAL1yMKဤabgလT။GF2ေ1T 1-0မCBT 2-mT 2-wjcomponents.jN.version LsI1-3 oPအ6w-;နံC/(1-3) Nod-;နံC/(1-4) Nod-%ဘ1နရီ0Mu29a86;_f။69lX5%2ELWRrU9!R55un6မ@pUU#mXAFu2^buL^L~^0Moj(pFZမ4vjc2း 9၊rI2း 4R
linuxb.:

9b.:
-j3k4ooGSmXAIV3rMHZdGWnvlEEeV#AIun0Hk-jfjnအဟsw3kV3ri^-#v50Q8Siy9i0cYKaHroot32SမaCtH။SiA;j3l1S< OM, 7.bApple Silicon^LzT<:
.b, 15 xZdw^5B #M;X+=J < d> 1ZသElQK!o2y၏!ွေထွေQFKl@P1I;,2linux 8h၌Sသ6ဆ1E0U~8pY:s50U~8pp:FON3:^J6Ij^Jbundle gGအ.=^Yqအn=^Y=9FJj5-2RZ7jXJ7>CJ6IjCJbundle gGအ.=CYqအn=CY=9Qu@ညBx_5:4M5PF^oJ+73ကူH0xlQuEqb7;vmM #a9x<Ny:7QGhအ2SOE4+x<Ny:7QG#Bk0q2R7L_9hxUaH;oLGOtDd_7EBDia51%F5: CpgD.9yhKJN q2U 70#lTkB5j;၏4mဒယOlHnpo2<3U_5fနp3EBDAPh6K9Nqက!@219Nq2+ qbE9!s4+!A59 dJK6Q9 d2rqbKI+u@7GY_50Gkj+။O-2XgP-EအV5i~ကaQ<PKh2~>TသNPKn4nu1rxU#1P-0H L@! လ1fီADAPAaပO~3lC,။rNလ1fီXDiyK+2VO3~+2VO3vထွRုzpCLC2LkdgC7v d%C0d>C2တကယ့OUA.l^2A3z/m-ရcNNEdN0WktYs,မိန.#g7~1P7#Bk0qNoxBI7ထXfdPFk@n73ကူHSlEiE7UzA85F^o7EFA^kr7ယခSmMY,ray<pbp+QiV;!TuကUpwDnzF3hR2+Tn z_4zh_AA3_-uipwDnzF3hR2+Tn z_4zh_AA3D+0jမtMI paqPL>_~N4PI0%8 + j%_pBqbHUp4v+b#၊30LPwBt1~0@G>~1@Gl8f-8f=nzm8qJarray%5G8GJ8Gm5e/8S-8S၏^8=.<Jv 28VIRg.%@.%y  -,B8ပax:(O:,z8t=lft5YNlH6q 4l#v 28VIRglNJlNmlH<VlMfA+B9a9—Y0N9Pt330<i~HcYအTNh<8=DwာTWRရ9LသVcFhB~Rc7c8yစEမmရYX,e= 2yစEမmရYY2_%y@!ူဝါဒ%_#1y@!ူဝါဒV_kvRoR=tR=G23မD~GQ# nfEF#rF##1H်မgMZ12%ngH်မgMZ1Q4Z%n>rb_m.F>YမeF>>JGTYp <ePDZv@D7J@DZ93J@D>bLq@.Lq@L@%LZURL t1PWnm.URL 7HZfragment CjPURL 7HZuserinfo CjPဤ+ဲHG!bEw1NGaw်IrQ^VးHဲhJN n@2~ %1မ2C@2C4AရGoY4ykiJdiP;xn7PL+s /ရ6DwiSI3 #iZX8EudQမ~HZD~fX7wRbDK9PHGIzqoGL L@Ps /ရ6DwiSI3 #iZX87BZD~fX7wRbDK9P>။GIzqorL44ojFOo^>pg6KaqK.wာ
SOLSTONE_PACK_my
}
_sol_load_zh_Hans() {
    _sol_pack_load <<'SOLSTONE_PACK_zh_Hans'
S1 安装无法软件包S1B 运行清单1C无效没有需要1 c1r 版本更新不一致回执文件目录应用C的组件S1 5TT下载 移除1I选择K树完成平台状态不是2w：已1的PiL使用0的 w发布命令签名打开3I此8它，VyS2记录S2失败，6solstone 的0的3缺少设置检查身份^ 。未V一次不S你e服务通道验证1的2T所选 B原生S3Dv 保留WI包含的 ，并。要路径载荷2AzUjournal程序不符校验产物路线内容然后，但一个不会在U在0桌面r，M2z4muxS 任何当前归属目标卸载与其启动用于上方的标识格式H新F的W缺失3wL9+J。2jdxk。iGSBJK 21L02Cesktop暂存这6指针它的11E和（!）中的可用配对接管角色1。c1RxT。9DmacOS  或再次即可不能来自此j不-未能现有确认移动重定向预期；#22s0或5j@F0IXLY9MZP7FO不正确X!修订号它选,F浏览器支持链接x上7。同一mac 摘要_，AW另一6已经找到）
，或的j磁盘映像重试) 仅2为0dv 与V位置加上升级含有如果尚未待8必须操作架构标头用E的%终端解压进入适b选项通过3k5I68c27的9DX。YFN0yI#。a器#；YIcWSmaX0YJfH。aI上面的I初始R3T库5%附属JUx3G入口T更改for t错误~7移入S4dy你的不受6WQX8C准备sche数据查询已l输出2将iGT如需批准普通它e的J菜单IDdZX；1了_、不N主机与g中x之外代码信息关闭刷新同时后i响应固定在E地址坐标工作开启存在J所属把它持有挂载提交9最低在后台;条+来源查看检测每天注入禁止端口第二管理自己未h设为B跳过这个8部分：
1Q，I1已J2识别3辅助CID0NS5~CB，M03C中eL包P的PL86时ddM3B0E的G。Mn the N（UHO；l9z必MWZOr!X后nDU的0FYQZf3R4X%79Hd@=h  3j_未接受cif按0gFNS的kwZ帮助，KtLZOWGT它U的bJV未JfWeURL shell与所请求的从Lem S会PG密钥 ID 已成功在b上m未获a的符号T（:：，F<e@G92以原子方式j5V.设备来Ez.>installc标签页会d@J名ZFEQD台电脑做UF处理与@Y条目读取可执行创建区段生成重新公开连接问题解决后中断参见回滚因此完整改用自行途径重复的solstoneoA/a可读wGT3U返回了  1) 全部-（B、Oe  1) 全部-（B、O、tSe  1)O和f
  2jO
  2j_
qO
qf
qf（3!，有无O均可e  4j tS
:B有主Ks0xyc从EE3i+要用7Tp先带r67以spI再T。c从EE3i+要用7GpOr6。NstNsE要X或G该_vc3U也1了KP3e，m4C2evd2e，M6OP一分钟内>该T2@N都=1N留下了一份空~
已有e1g的是底层PA；用OEG它#r；i。AV修复方法c4B^:。另KY1正-0处g锁1期间出现了ZA替换YwY.w4-lN：5L、jA接口约定FG（B >= 2）APG（B >= 2）C1与E或+组合gC13控制字符1t1P和 cli（=不明确）gd、ij4j5~S6 V要=H。例如c7gd、ij4~S5 V要=H。例如c6VEt_被WG和3Gt认领_s1；pL1U新H_由3-_由W-C3.4.~7语法1hq1hE1WU2N中C受保护的wKuNXn4uG二进制JK4u8!区u2K42分离已<xh2丢弃空g22R并<O。#MH或PIi。2从0RBcHqu5#到zH寻址Xn2#已<x归档l2x中14在/P之前，s一份U副本。AV555A55i52.已pkR.点2RPsfk1fk1fs0Fs未FxF2保护8!区mnm32ms后~mnxm2xmW22U342U0yd9490yd9n9K所=lDh的y4D674D6y4DhZDte1>已X的21>位于Tk8>PWy>P8F>3OB3>hq2从你4. aJ中TPx行>08>hEsnZsnZwqbQz2x中w4bPb3NIbnubAn的wJbyzwEbs后~w:Lb:zbnxbteIb0FbWUb2xbW22对照Vu<nl1较新u。2写入PM密码学Eu1 IB4MV7已%a由Y2_MqjhJh成员Rh数组9827每日G已#。Z#v4j_#-G5;Zrv404Cargo.lock J0~F@0~olIHkGHkHRHzGHGl~lthe 3er couldn't confirmWlast 3ed version ofWapp. to re3Wapp first, useO. if that fails, visit support.S.app.0500  - dv:iDv~dv^0源/827每日G已#。^6相同的1ki。Chw只会向前G（1 早于r）,r你传入了^，去掉它再6-801最f。RCRuBcHqu正在R4比较 Debian 3FB4S才能@3的WMqjMqa在#后g中找不到q4AN有KMR0u!P时B指定b测试y根K2 3nmu不匹配。O<tOD2在刚m的R里O。r,关了v<t从b，-0转发N0：2 3nhfabl213OB3C协议仅允许b回环lc2CZP2S3R+时出现0ZtCl@c2在jq之前~了u~gYJ1>1KDMAuzhAMU:NMUeU对0有RWU%C；A替换6LC；i前1Q和ICQ%8de3归:0所有tA唯一~t与Aft与8fLhI阶段9t8t有意外的wtLd与候选0DtFE比候选+新MgAYI；1Q；2确立YW2为此次G7nG<CNV9：“!”NV9：“!”（要6ev;；可,c3）8==回环==@=j;=Cc1；G在L内进行。Ca-的LCK'!' a可,之一。
C不可写；R该L5y,移到那里Bp这样两次1才Lt进行B它来#每-RB它来#每-R它a从0=zq9q指向+WoAAsl<Ag了v模式Unu有且仅有一项AUJAabW=A过大As的F9As了v:或!ZAAsj;ck报告的并aU,FckhzFK或qhCC@CkCb需J45彻底Y_5k与它+gD5qa5q95的q指向+Wo5的VXh5UmD514>350mD50Fj5:AP9HJ映射@Ho//k/R/b需J4Hl583._F/F字段0@5goF<锁定JF元TF元Tk55505!4>3。I，^O个0or模型1未X，先6r^。  -_:iB~B/cli^最新@9最fverR的4rprd的42确定 _F. _F47Kz/zH70超出最大位数7097k键+7b填字段47;/;H7;9<:8P9<Y<与内置的w<H<Y<97@/zH7@97协议Fu为 17被 RFC 8785 4 白名单解析器拒绝+7要求:8P为O（V8的P为r）E期间0变得4。F:。把6？回答Er: 2T多跳9或非 200 Z码+~<方O“C”与N l的Aw值“i:4”H~<方O“C”与Nr的Aw值“i”HIK值IK值；yI绝对K#EB^J未d,要修复：省去K，8会g默认gG。这两个接下来：:。4gZ或从b上e接收.>AVUNAVUX要6ev<；可,;）未@到可供p的dN#工具E和S3^/中AY被T。C W<k，0XN;注意D注意c1 dJ其h仍.着。M，jL收下M屏幕、音频或O活动，除非你在L里,们m。9v9vRiB其中之一v系统0NiS或者:：4K按-07源@D.在6前Ba.计划4.@B未7h8IB中h%ZIHE5规划34E PING uN找不到E脚本R%e3vS权限；6Euf!3vBZ1p或!3拥有e043拥有的004WvZ,的h结果,z,的WV与这台lyQHVeV未得到B7n%30仍处于g3GBZ1p或!RZ8RZBy#M8KaYKYl预览h未V预览h未7生产8的源u为4公共70已%aY2_MEZIH1恢复418和I以供#2h9vz Location 头^9F Sme~ authority把0和E换成x的+登录名和y5保持该!m。1个0让g智能体从你b的RX7把0和E换成x的+登录名和y。保持该!mB>S45。1个0让g智能体从该RX7Cv超过E字节S才能@3的W66以将要gi的人z:f传入O5以那个人z!:^O条0o6此.？回答Et4 1 7不得344 2 7R4 2 7Fu等于 components.B.versionV 1-3t以仅选O：按编号VX1-3）t仅V_：按编号VX1-4）t仅V_：@二进制J2bT0:@N=Y@ I=;m它们以O并接收UC:vu；>c诊断q5Th:已6:的!与a+。2 xH（A为^，实际为K）
w4linux 版9
wl版9X6；已将其1在原位Vs8；稍后^6p已1p；未a8已将6J>旧158p：它B的一项!2保存+68p以你3z6o，不要以 root %6。+：x目前还1这样8。+：u42_上的iB Apple SiliconwYK9wB _15~更高FC%<u!是f的一8；V lN测试~导致3全局su该,只+ linux 1R打不开。mc!>R打不开。6coOL不+4=pa=Md符N=l团队N9=的l%paC3所=JaVj,lnpanMd符Nnl团队N9n的l%D0,ZM#;,xKS3L走的是E;6让它留在该;，o^r后Mk,L是以E=6Gpo^r后Mk,L是由P3的8=6用oTp先oE6o，以便就地/该ZI再T,15d并可以gJo5记下这件事。9，M条Ek来记下它。58未E6l5dJ其模型1A>/中AY被T6Xp6<PIS3^5未1JEW<oI8LTLI8gVg;I;；m每个L0G它XR的9eX的R被9到了获准g;oB为03列出的aJ;。1C 3mjH。D+P而3+^。D，即P比3UDsN;先y#。D现在由oUj目前还1Ma，因为它B的库s1!。y1这些库BMoj2/pDj2/p（退出码O）QZUHQZjsHQq9的YsQA0sQa真实KI:：4K按-07IM6OP它会WK>一分钟内>该>xN还有1套P1，2P3的8JoL改动其中UK,xy1oXU放回tC#,^TK它仍像以前一样x里!。i W条rk再试-。这会1f，把YJp并Tp。仍在等t的H会-f%K2%的8留M。这会把65Tp。仍在等t的H会-f%K2%的8留M。rf还A.，它会与Yge.。32EdeC6EV1，g20e85带上其U,d前缀、:和PF。3AKd7。3中Kd74。QFJQF成员RQ4artifacts 数组9tTmQmkQmRtT%lQqJQq%nQ~%nQG的Ym%HQ5Q0  - tS:iQ集成~tS^Q源p/PFntTX7LkGLYm%HLkLRLzG. P4要M添加fv：要O，m/y5在末尾oO，通常是r。要-系统的GC获取G，添加i仓库D2所在K0不可写Q3不安全的q7Q3不安全的XQmHQq9的:策略QkQz:策略Q引用了不属于该=727%270abJc在1前已改变c8ck未配置y0与待X的1H未配置y0A匹配的待X1BtY>Miuzhi未知参数D未知GDD的NDDlNDO.此wDQ.此wD.的Oc2.4-SmeDp>-q^的片段D-q^4userinfoD要在此 . 中g这些LD7中z+上T变体4T前先EN;都Ad未dC未移到应在的nAo的sJoL改动它,/和f;：_-，#f并;/LP重启；f会在它下次a时开始66r此功能D/现在由o从其6nGD/;：_-，#f并;f会在/下次a时开始66r此功能D^/已在原处G，位于rJ#。9，M<o你y2器
SOLSTONE_PACK_zh_Hans
}
_sol_load_fr() {
    _sol_pack_load <<'SOLSTONE_PACK_fr'
le de 12 1et la l’Le un L te Fréer 2que e 13 NO pg les A2du jgnale capp.Pune ou à m on téce pg O 6iant L’ d:aKour0KBW1dédes estd’au 7iIfsiJ1contmuxd:E0re es ifsiJ1vérifiIs resQ1e nse gVAXPchargen J /ifmexEu n1aiv<GMR du t 15sé ne K K24’a ch coninDidesolston3 déLa qp4C NaHGqf pab0tiW :tionverminplaser n5zTOV80Msupprimon pE7il IVj me 0=a mexistmpos7Qmen0NéXtenDbo!cenYj paraMmacsWfichiEbleIr ées n ne 8=3e8;_Oe ont N1, <te<taJinstalmanans ormsépaqu5 IU7ur utiliIqu5gmion#UElaais n5zfichiers Us 7h sjacti47BonFvIfsiJn12pas 4Y. NqVK0C, 7J- teurreçléOu néouvterpaquet solstonrer gétWatiétaentsignoinNquiQnh0;lanYiJurE3en6argempus Il /G0prehant%Ztg, puis lienht (3)ève sla cat 6mêmPLe lcheOR Sve, nJèretes 3. etBd7~+eurifsiJnn1s 1ortirigaireautupcofcsponiT.QviYPiLxp4encore valécordlece ZtvavecUjgom/1Dbo!cencePg ssiuni7figurtrSd6DKgIocaturd5onRanal.lU6compAIG rest proeht Rpu kshLweA-0cfÉchecéchece 0laUredie T1Treecha ce ELcetBZ2qcDACITrfigur%5zj. Spb@XDtdu5YOn5 WSn0nsD0, <Bla platef;5Rm nécess>ZTRVHPQ
8uP#Un aBQs pVQwNsipond7ar c5bureentiindi4F’mz6anX1sent ris ouBatkquehti-desssiWg>#lomm98ô0ofc3 nauIjBEiage el0 pg se chémqpubliêIRced7gmiWidGfiublicUZs’à n3_ n’7UchHK1depuis  s_lisiscev%17sulBtMsigRSédu^Yapos opérmetIY3imbdisGrôleil /Ge a e LinH0k1Minblaiss0D7757 dworBdeuxOm dmin séGMR, -. rien n58fqVAI8+IEnUCtVHs T#=avE%J8M=avia JcFoco1kt S2,e du p.eh~os -, XhtVwax,PduqrcXJZE0n>1aboutiiOBj1aucSlEDessaimarr depuis WurY2bnPon8n3oit hJa, WbF ktoplmDcenrempla3dye tOPRusrfirmrnuMdKt ScichitecturrannexHsVmPRmDsoluLPWZ%sVLrep96kCrequêB1=a X0.laPor!CzFin2aNDpaW9H cgidGXrtrw1=@Ptef;e bD. Rien n5c1Dpertoi ;oisis CHB@etiMartefacà sWlaQ3=ri+, pinDi1a~Nkela platef;e 60livlancerenvoyqrQvZPcépeutz secK0h nZ.0QrSE9DtefacLmiswcofqbz^Rke oSgIauzLm nécess>pgsfa LOuMo9r2-têB3R1#DviSfois oA /Grô0’Ys y1l5recK0OetikanBendcsion7R34ensui38 comp d’O, 5L dernixpassDponun^QarQli/k6yN;Ub%Y1QI. U1yq9I5, m3extrnhH2g aR>rcHrDe_#iOimtat Erivdi%e Lj7QvSeo<BjEatalogukPc>xu=J>Se ,e.phQnUSE.ehtmRHquSal Cx~t>1WOt7X!CMomme FTA!RszcatureE2aqSq4mutoriyj  3) T.é#Vrf!LPommiX’QviceUTC1 tou.m3/u<.leKts em5>dgu0n>PQA8éinTdiNoNsoSrir. 7envqOu du^ du5w7;+e.-5p :/Pte/fmi+K/PBmi+pivrf4o:Kactuel<.éc53gxsve Iactualiféht i27nexiWlIncp,w0ChHpOmorçag supprim@llaysponisHmpueaurfNJaad!sHK2LS"3"VérifiinRaDférenY, TQuiy_38nom4r@dRlZSGjgT@7#CrO@Hci-dessus^e,eu symbolizrf4U sWongl5aRe dBs9N c=opMgE1façWatomiGDessayer.r/azrepN60.4accepX e/arri:-Pn7environngn<upaprès t9e vcu 1;QobkirAaide,!Aucun cWlUoù ileRe, BA3)
t"associgQareil"d cDuFo.rOZlaqucYa jfduitIquet6arge utilreinBmal f;rendvroblèmBjUR5ssocinavigaN néceOBu dCfoiv inTroZe,, doncd pm4Y4diffubasHdXwl6  1)~t Y#m di7(0Dau)
  1)~t Y#m di7(0Dau, s)
  1) L5,e
  2) L5  2) a5.Do5.Y5.YPqug(inclut 0Sal, :Ts:Fau)
  4) s 59Cpersonnel 2lanc5rogrambJ8>N^F8t5%EMN0VEzh!K4d7cuOee-le.8t5%EMN0:2zW-olutôt :4.8eIF8eINSdTRwO,AA5FVauO R8_C2E53_^I53_^IC8C0uHe6Outet3Tous Ws @s %ms9Nvi1d2ée3
9a,@7amiHbas niveau. metsl2fFaK5-T. Pg cor25Amk4tpp.U1YhtkJ0NrT+t2aV6u p;sD m+cé.dar<e jhn T9eCofqs disponibLs_pAQ 0QVeCiq8at WmiPh(>= 2 us)p3AamiPh(>= 2 us)jfhcombin0:ETAjfrkir4caract:08ôleDka5cli /mêbtemps (sgYambiguë)tquoi kfKc4, , T6.texlleA7tquoi kfKc4 T,.texlleA6t%F@revendiqu0aGlett0U@absb. CPeon’eaucun nYj.@:0U@:MjLSsyntaxyhell T1+ nrke:n!:oq:0f#!g_pDnofXXe2!2AfN62!uCpm6bin3s 2!XespaCtravail4p!uCl9+2qktachX<yéKIuQvi11i0q.E51yE<te tabTKre.x.ert,erreur cRm5reDI>INs saAfad!<e n7kuDI>DchiWyée.DkyFYEunPopie NfO~J8FI<tasF-06JEF-0liEqmontXTKDun poin~montagH2B@v+xrQv2b+3v+3vEvinchanXe EqproXgXespaCtravail4p515Q;xpubliuNX<gXenv+gXenvN#M5Q0DHge2Dobkir 4G3F2F4G3F01FL1v c3.iXabsenYZd 2iu+ ec2i5d ec2xNtN+ 2idOJIuU+jdxV2U1lèBtFIxpd0kJIxB0qJxVe,s1-I5S!qretiWLlignw3!4;51ksbNshellI2UEI5qYt+xrQvt+Dn!B=n0n3DyFB@~#6;~1D6Gture +D=eaurfZdDoqB0NX<B6n9zB=n>DD+~QFLDlabE~f#DDN#M~Q0qyx5IRv rQort Be. Instal0SBW%te.~T@n49mcryptographiGEa2Zx9H6qKIe^0%pgxFcv,que8p%KBoh~UTnyh~Fau8tasolKt0UTi.EGaquotidiennws%9vées.KL9N^2Yrecherch%misw2z 1>./^2jNCargo.lock4@:nZfIo^@I4vHU^@I;Q-b7ldoublonvmi L2@s-A_QM:@zsQ-/pSMVrvHothe Zer couldn't . the last .led iof the Q. to re.l the Q first, u+<if that fails, visit support.9e.Q.xKU^a4#@  - des#AQVHU(=L des#2<t sgC@i.EGaquotidiennws%9vées. p#JK;<E9V+m52GNs SBW%B(ZanXri_e UC)D mmodifié. si tu as n0-Pp s:yopMKZ22B.lo_a,erreur cRm5reaIen6s#~aWLBs l6Debian#Bkquel^Vd-1BCk17-1jattribuud-ZuJtlIaiteUn^n7métait PNk2n_a2U1rac~=f9YqQuOjFC=Be.gtGFgtMFgMft3 #vien~Csi tu 0fermes,GFv9;, r2_ports FS3Ln3FKTY03.~Ze,s1-8r=V4ori< GZLhô;1bouclagkFÉSIXétAÉSIlors NaAHôBXWYAFn injecX avcla pmfZ%InTrupKinjecXHlaBsh0hICJM86Ja échoué3@6J3E1IG0mauv3=E1Z8Eb7plusi_s attribuM003E0dhme. pQ e:=m+cée.hme.X_1s 19O;7dmeDw1s eMs:#0xF,V:0!2gw=PquegAOu pDvugA#la6le8Q,MG.ha+8gfxMa Sar<e inhkF>FR=ocandidat 2xMV/iC, p%BGbcandidaBA7!RKw0e.X_1s. ~ablir #V.0ycaN4N>Rhh.éd c=NSéGu6QsSéGu6Qs (ZignoWcu,#G6oixA-)O2~p QO2~bouclage QVerStQCrQaB. iKef%tg.j nJ9Cn7cbdilswfaitznti%choix.
~Tt<.e g 5kPce-6àEllay:FY2G8 Us 1puissko<tE/mêbtempsY2yer6aGlYq dEomp!Q6aGl71provikEsWScVilxsWScsor~qarbo!cenceHwce F9m16z0sfa4H/pSHw/1PPGzH/9rxH^USh#HVtrop voluOeuxHGSi8HG9!T9R+fn>Hn’Gaucun cL<sa cLJrGFb1qj>sa cLJ>q_iTsW%=J8=T8=FA@ru%0=Jo4laBsUfpvJpJ=Ul#6g:dJr6/@UdFVilxdJ sor~l#0g:>zicg:J0fJx7JRm.!sa s1-0u!xbNu!=spRale WmorçbwClist%5nZfs T4ve T;;zrf_aA_;M@ru%g;Vrve JqJL9,Gn><~bw8vmp4i3!c>4bTjNr1NrouillagHbwmadX9bJjmadX9bJ s%8s wxJOR4#0aTLaQfJRm. ConsulBsa s1-EbDsolu7<Si 7Nmodè04m^!E-.  - OAOVe (=AO/cli2La2itTC4+ncla2iV6=T.u=7TK=3exkkb1posb>./pOkezoFXe Ncbe yà ccde8e6Pq;e k3pnombvmaximal4chiff!6Pq;szPonJlcPs en douJw@vmp u%geLPY_;zocY de8LPY_;spRalHpegsdqzP4ByavinXgDedqzP4BssbtyUzoFXe de8ebtssbduftoco0Ae dy1ze drefu<sYys_46list%sfas 4ori<s RFC 8785 wze exige 6x>p oRum (xSle#)am devenu H7p;9co. Rehp.cE+ ? DCs %CARedi-à plusi_s apwTVYG200 w XétFL5,XdW"C"Rvhe "-:4"J6des#L5,XdW"C"Rvhe "-"J64aSD_aSD_.!Fa0+ absolu n9FreaCEc:usT. Pg cor2er, omets 4, 5p @qhtlnBf4.Ni@teC~s..9O8 TaccepB0Ffn9Ow9;.0=jB0=jB (ZignoWcu,A3G6oix#)0,U:piveo=ZtecXaC ni AjD jjéGO. EpY#-KSdJ.AvisMAvisGdRHq<Vtoujgs monXe.sj, ,VOoit rienGEran,Gaudio niG9viXw0UtcGtu 1L9vwFtg.U1y>,Sy>,7un68 2.E9e8systèbnexploitaKjpNmnVeT-~sL.Jtu t’y7nec;/.!<.O2in%WfuMenYaccF Oo<T0Pn^<ueétait in~sase+fuuwfirbF0#qz>4y6M^sdq64pu p47/o3n_PINGAqUsScrip~7q6uJk2>GKZ6L/bs_L6iOW9accès <ZKr.!L/bs_L6iOW1l!8u_a:cLl0u>:cLl^9!n>^9DsulSWbsenY8^S7 6^Ss1e 681KAmo1JsurEhôte81KZ8uwfirbF0138N0dxIee RsIr^n1l!d!;Kf7!;K3 dyexaO0:F8_q1=6/@UcbH0e40eaperçu +DK.aperçu +DKdorig~p4producKdy2H pm>e^0%pgxFcv,que8pKB-6DcupérfV1lète.Xe q19ZexahnDLomt64sHr-EChangeh~rTW,X 9t p;6rrecM+YGCslcM5pUt2poouNt. 0serd port perm5U9agMsj4Xbv3G;.+YGCslcM5pU. 2poouNtt-4,H. 0serd port perm5U9agMsj4XbvYD.jA64+k3e Eoctets#Bkquel^VExEute<tehK0bB#~QaV.TGG+_>s J cPomptep#3.<T cettPL; ? DCs %FgO1wdoitzrkir 2>ygO2bAO2 dyégale à~onbs.O.Bg11 U3wKL7gWv numéro (1–3)wJa7gWv numéro (1–4)wJa70bin>@ L7ZVu92jjs @s %ZsRsj9Bw%mes. Ouvre-LZXQf5recevoir iK.oAM193.!Ldiagnostics %n4la supp!SN9zMf5^sbN9%mignorés w.j=ZE(hAcobkuA4)
5linuxL

5pL
xcE+dYd20en placelCZdp6Peau plmtard^ a j7Qvéd^Py+Y^ a I^7ancien1h4pu hVulZA~enregistWunIramèIiss3ce.JcerPKYbB23, s:3ertroot.ck^Py/Cdi7sj.ckxcDE2F9y_.nApp0SilirCbHT9eL
9e n.15 TSiulXrieureoA4hGfim20ofaitIrtiHh6Hdes#o forcéAXsfglobal%6Z0testC=opKo7Gseulevaux Us linux3hC-0u4+f%.3hCZp%.UL7z/@S4V8/@9qbund0incorrect/,6bon1éepHzxV444T.udTHIa SVe 8j1v c3wsontzceux4b%e.3@S4V83@9qbund0incorrect3,6bon1éepHzxV4443e~luOe3o<#TH^A.3 suit 0canal CH7y garder7:M48.Z,/tcGCH0R7:M48.IdRIr sWropviH0VEzWl!:CK~F1ee-le8-8ad,5Ym prêt @lloiHi0NerE>7CJNer.U!Ry0L5eqs.8aVRH71qmodè04mD jjéGOH6Ser,GKA-8ORmJ EpY#-.U69wVe pQU69 @0crSj9emetW2tou;seules. OuvvvGQK6RCr-N.gp V68.gp drriX hor0qcrYuG9éPvYqu’9fichierKc3#.jcC=Be.x_ mA0UK5yiU-.x_, /iKm p%t quP=B.xjG:vR8. tel!:C.c_3ks;32Ja.,VaCkmarrer8, car Yluizlbibliothèques1-L:Kp6mêmPom/de.,,pu ~1^M,,pu ~1^ (V1s1e 3)/zLj/zLr1B/Pomp7SCe n78/,nCe 2/P9vrai Fre-@B~sL.Jtu t’y7nec;/.!<.Z@BIC8Kaffichgu. -YuHe6Oute.ULS8ièbhJe3, cDée n p!owmodifiera pl8TH^Fj.ahre:HkFaC5i<8-C5iRrepN6k1<. TWafoncMnPvavq,eC. M#4K;yMe,.y transfx^ee ^.w:COvae-Shwefy allEe-.yMtransfx+ee ^.w:COvae-Shwefy allEe-. si ,PCassociu, csCe oaqu’@^.C=i1ay5rogrambFRHydSle, @p!tI:oDfix.0!5bRe nés t0j.C=i4ninvb>l5,3.dinvb>l5,yyiVin~sas.oZMnyZs8tasol2M;_z_ A__MV_o7-M>A-sc4vHscoZsB=aux sV%esxKsR4#M  - sAinXgrf^ (=As2<t sgYL T:ciLc;AzA~7ldoublonvmi L2@sjAA=aux sV%eszA A_AM:@zsALa ciswprendzm2ZajoutE,-,LZXQoC7p-/ajoutcIafin, XRralgC.Zrecevoir aS7outil4NGsystèm.ajO^pôt 9eMDTt0Cl9+2xLun6eO^-dangereuxxLunPidangereusexx0nIG.olitiG1988nZ1let0n=Gauc.olitiG1>x sort ZérimèIl+s qu#g:H_U^UudH_UNUu3yIaK avcsyfyZ1letcnW+03AhLcnW+0XPor!C UphL. exaOe FiI8lia échoué3@lksU3Arguvin/Mo1in/CWnWre/CWp nWre/Ar<%rkHoMAr<%rkHsMj n>AFSfa^URL n>MPeoIdURLL9fragv9tMdURLLlinf;b~saN 9tesMZ~sxQs tYshellM_e 6vari:>CwAte 7FOlajer.=mRé+RéjRZPc0à saAos:#c5iory~cheraIs8JY+metW24omZQAz,6ac9yy#ee un%;5>. <wrekmarvjam3tout seul. la n;+hà sWrovinBsage./M<3ks;32z1M<324omZQAz, Yyy#ee un%;5>. la n;+haufvinBsagH<./M-TWadmis 21,eKm3c5i<E>7-.YlUs
SOLSTONE_PACK_fr
}
_sol_load_pt_BR() {
    _sol_pack_load <<'SOLSTONE_PACK_pt_BR'
de do m sa nd1um NdPar adoda os M 8o ou 1 a14PR9foi con6d2o 1que adao 0instalem aAV9estjtta no : 5ma  1Mão é app 0Do yizuaa <te 5RLdiáwas o OcomCv9r ativW :Ha 035IdoenlRG1/8a perSoponpacoldesforhdistA#3se s 0reg=rr 1v, e @ 7;D8o TStmuxpelQeele o 21,VG6.a 10j4ldepois GBwGIxQnOpRdis.uVe s0ra 9rdele !à segudeleg2, 7lw diretOam TentrT0u+P1or o IdayipreversQe novIr tem f an17 5ut4eçdalhver baixte linproiniciten0/Go caminhq6Roo S=o /Bda@l>DtsC7lo k027:otnOptPo acima4VoO digVb, mas rpaçexecumaná ioninválidenamenlicPnfic!-assinalterido4Js>Ircrimov(m)abQ:ovr1. _Ktém o 3o +a roXpor A zna vai 1oe BR8KfirNir P%Go.0toWe#X.pró:o exige ainAdownloadparpossívelanlrio atuxalres.4corz0árvoreo rselEpacoteao ãoo iremgsess%nançTrPara 7tgcis4Jsó M!pare:nk4Ctr1t0, 7te~ávela nmac recal m; 4po0sob vesquea% err^xassumiescolha Os faixfalXvalá-loondeix1Wpore a ro 4UAu2EO MW; a > iLH;DI1Q_iM X-fsou9: 7-DenhjodanavegKUiu kk+a ournalRa.teiro veriseu o mKLáw. NT2YvyhUpubEterminm9serviçU!3destmais cionser targetb1henteex=qJHso oa @e 03o , Es%macos aprovfiOler UinleguO5ljc, aciaLP36N/outro pimagS0disca 01ka v1Ydos Ra Ac21Jfeisem .!REO F6/7;S5O %7ODSMBJg5; veja P4jkF;reg=Q<e r02R. campu8y90u~Ld4 QNzlVQBW2Z0fsEy/Z:, #XUdupEas .2a~V6B10!2Vpa8 so the f~CKGt;NvWqXritetuQ4.ouendereçO 22M^s substitu#a5anhvfprimeiro5rov8ifVecAarquFivktopeBaceiiCtida0r.KcluówFalXartefatdiárimesmo FnuNo xO /JJ9Ktrcheckante6õecargenY#20Zs6o x32corrig8ipulOA+GBurigSNíbs U#sN) 1púbEKsulsaíAvez 86madaS2Umal;planON+9s ipRmanuFD0dire>KZQo +G%wk gserv+semenuVitiKa stir revisdyalizLngbleasai á-lálogo yder a 6o Sdeteca za c1<respost0Im. Re-01Vd2MA-2C5acoug2H, SKte2A, RO hs52HO kO ,Is 7Ce=: MO A: inpenC. _D/: cSmtrab<=guard; gservA 0YLabrilo la C3iGH:otobk1ir: Ga A;%h~/B#=vNa 4S7p,0Cusa XOk@LHpin ^Qv^PHPte^a @I=  - K8,W  1) ,wSe 7. .ESê-l7; <inXbva.mal;yf17DebFwBG@HVJ%K9mGopções3z (pa8: A9D5leh_7GLUnAj8nMmSelEh_oj84u_Y>!m9+;a/re<1<l=6E^0Vericódigo pedidaa Kexdo <e re:DtKhec;G8a O D>W7^Dfb,es,G<IP.7@TO 8hY5xoJyt1-Ji1KQu2I~as bFcjURL auxili8!hostautoriLgerencimíniap<oshella abFodcoorCTo Muo 90tE4pô0on0AVá3:u87tornO nom5#lO rmitgSUn1#o. A roX+TjwZdia FL6HDIH%QgerEzt8VIA@EV,2R/Y_g7-80;aatômica você 7gssAe 216>simbóEo obrigatO%ajuda, veja interrompida, h.: m)
ambi!07TNe N3xdispositivWODZo V.Jtu solstonplata;/for Kfiguenec<jDteUm oj9cabeçvtQwkg3Dtba_0,, entdA uX!devolveu 4tu1qUN (W, w)
4tu1qUN (W, w, 7)
4fboe /
  2_r
  2_W
  3_w
  3ss
  3sf(inclui o .al, 0EWw)
  4_7
6Z<E;~DNWUe_KM2gabt_9K<0vB, qo ^a2ISa-o.2gabt_i4K9-J1.2zM2zC_hEi8n,m@actambém qMCT5COCXMOCXMMTo >pt6Q6minuto OToRB8cIs6P/vazio JUGj
jn=c;a 10uo nubW; ie-NKFc2:,iy1, 0>jOutrBaUQa trava ecFa3ceu durva Y; nTJ9ídoA F4UX8a u9Com.^~Cdis.íveis: r, /A <1YatQ1UX(p>= 2)oIUX(p>= 2)FIrbinG:E@FGRr caractere~YoleNdetu fve cli -So tempo (Tambígua)Nqf0W+1, 5 E6. Zexemplo: 7Nqf0W+vE5. Zexemplo: 6NbM7ereivindicG8Yee 8YC7ZIdf4SnTjo7UHC7UH>FVsintax5= O%o 0taFXhFo wFT>7Ox!;Lxtegi1ceBN25eZtQbináriB5eesp6QkrNeZ1j57:anex+MBKP7:cartDjevazio7re 2GhBkEHIx.Hr0H_h9KBIe x7extrair 26Bo 6GZRúdo7extraid#NtG2K9.7f2f7m8jcópiFF:Md,m28S2DVS2DZS7mont+WPbx.tQmontagSygNu<H@T8yu8yuV7@rinJT1V7xtegedesp6QkrNn<njCH-DsuCn3<n3Mnj>7uth57ut+z%ya5aB%y7led<agO/Rou.qvaus!5q%o =5qv=5H^D/57^+flV_o jodoAvCa in5leXf_B.teirB0vV_phões TFWv.HP0_Xh_pwha~21Rseus JI1=_Ca 5_o w7retedDDHretedDD4+hgdjRb82fgN4P2C4<b+leituQD4d.teiro4wgsuCH;+re<1oygd:o43<4spenClVb+seTV4F>43M4j>72g2ZSrelLà <IP. Instale jlja.Hescreto NA KLOptográz#lfBf~macd6W0e4+I:o-O +W>3wYzimembrQwwO arraygyQzo 5rgm8O/RpJuPs. 3u4asX5fbusca ,7e pS51issoX53Cargo.lockbYzO <UYbDYb5YYVy+-9sYYhi5^eY5O Ror @1,Y1toL.w~RCcouldn't gm ~last Rled hA of ~f. to reRl ~mfirst, u_Gif that fails, visit supWt.9.f.3QA6Qe1weDesHPwM4TQzo 5rgm8O/RpJuPs. =-0nGWB.MN5/1ia 3a frenl(2bantigqc). nTXgGpassE:X>Go WissWfk=D^.ro rWl; wB_h9KBIe xun5lrs8hõe%DebianlAt+vCdW>dWH_d 2uGb# :NtPEs,ava-_a0apEuo c7r5Uaraizg/Gtícia Uária 6vsetupF%CTt-E: K-EZM-LYqtOacabOqrgGfechSmK0LR, en%e pWtpcZm:F%CUaus!E=um.HRhHP0o I21e,miti13.~loopbackcFstxs C0@Fstxs C-r@. 24QcFsa injetT.A-L1+InterruprinjetTA4>np.!YZO V#^VyZ@r@LZ@bZlv-TyZfnL; nenh6m=J9ídonLneJZeC.:BBJLEx=SJZW6PteWc#,zce -@5lH6P/únicol2gzdidol2TalGfa_0s/l~lsF4ines,TMa%#4corzdeu à candidata 5A <C%ebja Oa candidata @o D#@HsLneJIsdvaIVabelecidaHgmDK8f2#3Va iESeleoBA'm'SeleoBA'm' (3pulD_mc; N: :)OnO%On0loopback %Versda%Faixx;o %Fj9UI; /Ga6Nf.F+!apEuBN'm' qjdas N.
Fqgravável; ue ye Pa-Wl90M!OdupRp4seja~Ps -So tempo!2cTr!:Nt8cTrAL#g5X SUiEX S3Anpria #64ma KL0Ixra6l6Ik6H6único 56+#E6q0jnS#6egran0demais6mj</6m6@E6/=k64mPxl>Dto,S4in;ak^TYPYQ,VQo !<SEXAVO A1bO A1h^#JAVa 4limpFvl,T# JCH_CUiEC3eJQo <in6bWT19B15iPS0o y9xy>o;I1eO mapxJUvbDvb3Yvhi3^#J3L.WCFv;Ik41zO qQ;B1ba01b3lockg1zmetad9~;NWOmetad9~1sdBRQ31A61eO vsetup 5iPS0. Qu2~k2Go. Se <modelo 5XtB.1WeJtPW/cliMA lD!aeA Ea AlD!!y~m9~a WP~BIHde.8xmacosk2191taa @0cat5NhT@jo qB~exce0o máximQdígitoso qB~zUVchaves -Ps Q^qo JDoA PFhTPa jA PFheo;OYheO 0Achave t>embutidoO 0Achave tzktT@jktexxtocolNh^1ManifVo rejeitG5analis8listx,missd1IRFC 8785 QUpa 0;O2(>y ea 0c)Fficou inN durva KE. Execul>jmot-K? zAbc: Re:DtQváriBsaltos Eidiferenl0200 QgMO 2'c' A/nua >s'::1' 3%XwO 2'c' A/nua >s':' 3%X48Ror8RoriM8ZabsolutoFCL+Ou9,iyUe v0;a2>;Yepadr..Nema UyEfs. >8oM7JX6ZQ6oSLR.NoseleoVtaNoseleoVX(3pulD_mFNi)Nenh62#JAtG3iEFCnS@7#YxSK. C-3Go2Ach<,.AvisoZAviso: 2JI4a M9Ktinua montP.~f4GXsua tela, Váudio nSa uiLbárexkso ateGu4BYf.!9qu2I~96Vs ;uD9O s=eao,acionEUto 59EEfs: >a D6toOKecta.A TZAPZ=!LAL:po7@~9o #Nrn!^@us9=!LQA #4gao sTa yab#h2delaO -4r#ejh5O PINGb-lO sOptb-uGca#!ypo,b%^a0ac<o F=HIx7apo,b%^a0FHo EaO yH%DNo yt2H%DNc6Dk+ausência E+zE+vEv!a VY0.vbvqgmoasO 8fzKtinua IY%pFHo EaO D#~o D#Linsper0MO ZTxP_cat5o LLLprévia p; noJLVta.prévia p; noJLVtaA TO0xdur^5do tB0e4+I:o-O Y2>7dDu,LRtanXca eC.3inspeç.A ExmQPo Xso LocatAMud>xIO/Ymo exibida9a 2e C5login 3e 56lpR28zha n8aberto. a UWXU8ag!~hk^1qt1LR.9a 2e C5login 3e 56lpp8zha n8aberto e IR45 ppa UWXU8ag!~hk^desse qR.a Ex2exce0CbyteslAt+vCExecute7te=>Ya <a OcusD97passe 2e Tre B:BY<a <a=-2j~8Orn0,? zAbMo hF1 GRr 5Q%hF2k~F2 ^iguEa Ments.W.hAXe 1-3Hr: Xe85número (1-3)HW: Xe85número (1-4)HW: o bin!lDN 3a :oTo5O8c:IsO^cIs. Abra-B3h4Le Ger i6ões.a o,L1:BliBdiagnósticos 0A :oTo#4Le o iníciNo;apul9s Q.F4Kfere 3C(s+obti11)
i3wux:

i3mac:
Hmot-K; AJUGYlugar-qJK; =a fGo =tarde-J8tidodmud>a LAP-JPi1K4vBantiga-JK: Hsalv8j=0k^az. 3Pê-lo<bsua npria Kta, 4Yroot.z: a mud>a qZN M.z: HO85M/Y9pApple SiliKCat5o a9:
/p915 Eposteriora auzticL@lo 8faz sl1/; Nwo ganchQteste ;çEa fsa Afglobalb,Essa oprRe 13RpwuxHqdqpRo wkg=0.Hqdqp==0.y3ptZN yMT0i/Mr0!LMsequip5LKPHCB0L12u9A WTT/OJO/RE4sdgAt+T0i/+r0!L+sequip5LKPHCB0L12IHKGDoj%_i,K@OUXPa cU8tê-lo lákGJ31mOqYcUiSkGJ31mOJ#5npwk1,U9K<:B, qassume 302ISa-omA3J#e UprontWuso4Fr^8isso. !kCGW^S.X1Jt 4wficou g0^s.O oUI4<model95#YxSKUo-lamWI@7O oLIbC-3jX0^46fsX0^;o canalg;6O^iam; RcTm3iSO mNrbCbO rbCJre:G3;Fcanalg;o QA #lista algq+#3.mi.7.CTtz~e3c2Vke3:.zM, HbjqVa h..z~Ztotalm!I. hfique-JCB./~agoQiN%.fqGy8M, WOLbibliotecpO4JRPsGHp:e 0-jf^Mr .Zf^Mr -(vm)sHFVsH@;o Vsl6@digV BdosH@5s+ZrealIEfs: >a D6toOKecta.0M~3exibir 6wk. Rn>ptSate6minuto.OptGUncj, 1npwk1,%cJ8nodas duas,KMAFrreZ6fFEste 5_m7Este 5Mu DAfun>a YasQc. 3-v3B.=o Ss, Pe -369e 6.. qqUamnc328s2q4pu7ir zM.=o Pe -36Nmie 6.. qqUamnc328s2q4pu7ir zMgfq4Vit39, A3iN3O-usa.EstkGKDxgraacIUK+ny, u_>c@0o gfixo I, o @e kc1FV.EstkHinvent!0J3.m.O invent!0J<k3/Ius9.3wozimembrQw7O arraygydzhFUfdhihFLF3Aboza1AbwDw3ed!aBZsums I9s3dA6de17eTmux IntegratAP7M4TdzO <_wSO YVy+-9s3Y!aBZsums I9sO YhiS^eYSO Ror @1_o1to3adi>DmiM9:3h4ETo 6Nxo0%fimQgerEc.3Ger ,5it1s=ema, adi>e o repositO19ZO Z1j2qgravávelc;%QA inUroc;Bo inUroc9o MWGpolíticxo/cRtoQa políticxoYMhc3R%BJdNjfdNj2=umpmudou .AYp~pRto.4@G2Tfte.4@GPjflcorzCte; inspEe M4p.O Z#^ZyArgumento :nRoX:KhecidaZComX4renComX0C4renArqu40X3DesHZArqu40X3TmuxZFkcEsquea0,kZfp.A ,;fragmentgib;A ,Vuserinfgib;3us8Bfs nO=ZPa variv23CS3YDohB<Jt :9a.Jd9u9FJi16lugarWo ^lN%cJSm2e fiam: 7eles buscajkXRa52nunca reya sozinhodkreça bnxiawkyar. 1=oZ2agoQiN%, 00Z2ia: 7Abusca jkXS5a kreça bnxiawO2yar. 1=oZ7O xu0Qc4F_. !k3jx:8,s
SOLSTONE_PACK_pt_BR
}
_sol_load_id() {
    _sol_pack_load <<'SOLSTONE_PACK_id'
an 7k0 j9 di1y ynya Q D2i anguntukkan ter : mem men;t dj0;XKj9 p0 t^G4f dS:7OmeZ d0PeA7asasi k1 di jen>ins2 mjat Cyl2engi p tmuxiniA1DmenperYi p0filePoOrt^0s1er  perUi MuO didukTstatus;Qsn4yCO T^WliksRtreeak0latformalahini 4eubah Vba o,VDILmrruurnalPkers<I3c uatcopot2p X sRar+catata@xmCmA8iliadaintbaruungvBatau QrPsunduh 4O4emba p khapus>z ber melC/2ayloadbukiapentap=Zpjelesait^Wk~qRaholehqIant s^ kechecksumaG0: mA8ka, V,3E t dOWHFituamaMZN1vyva qIdmbidakaketti  dar jlAndalalu ypemHqindah4q saaU mu tetapU1ber,3292. UntuklayanKTmumemalurunt sppog (6) fjl tkon06idmbG ap=asiUM3Zlai x0uyl2wWf2.J9FPhompalanW4lvkkwelumlagiinyaHeraliruteZamP01gun_<Hb n dterSi, 5.i enG0b6 bp6R t;l sendiri; p:amacan48.apcoba q kTgXebpheaktifYC0macos,EPj 5analIarCI2a (KpkaksumGLktr32cath63DJheadz-@nHs<1;!l+ >
output#:4o8 dapatcocokHAG satasitasalihgagalerifik. T^WPRz%<gtahanE0Emiksa emSk0lainZudahAnveZanyaerim pc268b3Jkcsetujuebagai jwDigest  Wi PtViHandlRute Untuk0K47 d~O>jkapar2 selD1HrPkelol sekHuh1+<caaK6by1^aeasrKQbf5qRZlJ kuncgYJSM.NnFegxmSRJ,3H!RahTbacaakenxo#S%:cmJz39DL%;iksayacf2J/4pWyp246Formhootstrap penVd4FaioqZidecar yekstrakupgrade, sehinggcF< dahuluKuernbstalvalidanifesuk0utzbonativeAlCanenylcurrmtefak tBBuk1rektorerbit,ediargetlebih treeBja#an tautalamPY mas baruTguagi0d0t_0 biassk imageakanOIasC pja t pbkkonenH@8Su= _mkema temukanpIke!browshandllagi satuyimptmuxi Q50y0Ein2 mc mE the  macundelOQG;atalogG+ari easi s3 jO satuD pkx s!IGagarI0orbzUika . Setk0159 setl5. Rerlun@L,W5WE8r6F%di,5^EalICLdiqnUks1@#TEkeQ0jnv (qan:YanaK7Ss3T^W1w4azisN: fA%gun8#0  3)dXfxEgvuN-U; lihh  1)-sveasihalui xHzM;!izg#minal!w,:1>: AroharusM sJNerer p-harap2~at kR3ke7P2=j_,^-@4 pokodekoordinxS%K hs.AIon5BcGrIjMerFile+aftarspFe3fBLuDF8faLxduaL14#28firmZk=latmNCommitNamCRevisyF4ewati deteksi konekshellpinPrPimeuulisali seh mmmumapcunGPmRaesponsKformatwbtempat8 bvuan, lihhU#putus, Ui:1)
Cjadi shatomikmWiughasilX,.8%namAysetelah p@+ tevA79tadaJBpuz4 wajib7 tab3 _pemvVmcwlatar belakC pj pA2qCkatAHbFi~olstoneesktopkonen sudahandat!eksekusambil ctanda ter pub=ke7Aangbt28i2b3elah0^eluncur keluarmbacaecara 57as!pjbtStatus dup=atabase4rr<sitekturL semuz:EM,R)
L semuz:EM,R,l)
LQVd
  2)QT  2)3TERTE!TE!BjEpcakupFminal,KV tanpaR)
  4)lT/homeq7UHci1/9fi2vX5/o8FOkK/q pFLSG.i2vX5/rF,K/ngvr.i.Ti.9/IfVGi M ;,: Ds3 jugaFNJ, %7QAQJH69AQJH69N, %_an8S<kIit+QSemua EF1Y kosongFtinggal.
beLbi3 tingkhrendah;!%6Tw6oc8baiki: /+3HEq.InsZp~ o sedCHegCFi @75 muncul_ama h;-PgviX3- p~JLaG>: nM, dVBi Wtrak bi3 (an>= 2)<i bi3 (an>= 2)5Tgab~A3 D5/: karaktzWtrol<X3Vcli shbB<0(sumbzambigu)oZ8169, o, /, T+ 6. contoh: 7oZ8169, o, /+ T. contoh: 6o13T%klaim1tgus- HVuNL1/1; oOY41%kelola tN%kelola t=5: sRG s~3jfiRDXipoDDXiC@D=.kD#lindTi7yF tujuV7=,binZ7yuhruC kerjcc=,M7<hepas;1p4NyuC iG kosonghYVNr6. Perl_i 4XS0.qGB6Rkes^an4A 0hn1x tuju0Gdonten8hn arsip1p4N.<X1BCQxalin0Cs323hCvEC2Ns6EC2Nb6E< me-moP;8ititik moPXf04YqcYX4YX4ay4a6dG2<hindTi ruC kerjcciYi^-su/2YPq%iNYiNMiiCany_s7Cany_YNXba7ba YNXba YbCW->.< bahwcoz1-<je7< poze7uK,7CKbGD4 MpQ5;/ge pjdl>BjRzfM4 >j3uG>RU4jg74 baris1 mA3Bt startup s~Z4 pj7jD7CQ0, YuQ0, YiRXf^0Neri6Bf0iaENiYipbaca0Yi^0pozipoDXfYPq%fj:0D7f^:aniNYiaMGDib3ayiC@iNMii<^t1WFhadapI,. InsIZQ.u1 0VeZkriptografis.XCDY#JO %nWEi mymlink0c~PognInNAnggota KR@Array KNpc/Hasti2bahwV0hari05.Ag5,HydsiksVxek2ariPp,Hy%Cargo.lockNAr+:8~:8M:U2KFo.UJSU@UvKu5D:+6yRthe elzcouldn't confirmZlast eled Uion ofZapp. to reelZapp first, use1. if thhfails, visit support.>.app.;Ruz.RuJ  -R:J DS1RB: sHNpc/Hasti2bahwV0hari05.Jkbali s evaAq.di77>oGi ke #Q (6 < l<BQ).-P2. jt4Ierus2oOEOtanpa opsi ;AYXFS.2YX.Rkes^an4A 0mjY7CDHbanding2Un DebianC7@fsu~Iu~Iu63b@PnDiharap2bb a7GagalG7RootN tiruanqlDM52n9LGw:1TwSfwbtG1>.. jika4tutupVTdgoo,FusHort3O6:52n9-3ga.qX>RU4skema1o4izWD host loopbackA,19BD,19BatG Dhost18AKed!4sPik2s3 pen/0RIn#upsk-@PsPikEUsp./hS-sF-swWXJ~rqUhC~wJNAi a.XJk0t6SA;-zl<PgviAR2tVa:FiqAAdaVW tanpa 5P03W4mAi t!UgvYZunikgLa:4mGudgL^jgrfase a:Jgv5graroGOFduga f~NWLEdidat7VBvW (Q) QBEdidhD,W0^~R2tW;x7PH~Tpastikan7r4XWTW,lm0m9V '6'J9V '6'J (Dh>pu,:9gan: o)SHuHSumbzloopbackHVBrHKBH5F=m0tetapgQ4< a.5dhn:>'6'dx^k pjan.
5Tt1; Yz5 pIke sanaKf=p dua Uqgjal0bB<an=Dsax 2=Dgnx 2w1ByR#QR#y_<O9KrY!Orskemz+OvP7O4GgOd0D U@OF5 besarOIK#w tOIL!0V , p#!+O9L kB5#Ohapor2#:Wb95#-/#V pog#-sm3Sm38SmmSm3vtNp-bBih3.5L_eIeQey_t; %3-CM%bcKU84px%>xI<i bi3xPetCL8~L8ML%6m%L@%LvtN6y3pj3:_ximbo=f:IxKolomI318~I38%lockIxmetadata X3Metadata Xm;3uz.3uJPDMcKU84udFaiP1_. JtUmodelcHQ5q.  - jo9:J Jo91 jo9/cliBVBrFSJhr6 ##SwL8L;8L1W#7Ttentukan#73lat keYlat55Dhampaui ba4git mGimum5M%:Filh(6)%vkolomNKBY;5KBM<y3MIDFrY^sematEIDFrMUrYlat5UrM>rotokolD Y 1%4tolak- parser skema dv putih RFC 8785S%.revisy31 (pcBh0ad^ revisS)5Ijadi w>_ama N. JlHEq.pIG!? jawab1X: Pjc0beberapa tahap3 kode_ain 200SBfOtr61 'Q'L^c'o:/'A1ROtr61 'Q'L^c'o'A1 45.nilai5.nilaiKf5slukhabsolutw.o,G3c8baiki: jCxert_/pcLH default.BaikGikut8:M.OMN+ItaiBMS.6u6u (Dh>puVgan:9)6KGF@D4-ow maupun D5feB=. QP5va O7fb.PberitahuanSPberitahuan:1F8i;E4-moP.di om, d;_pta layar, audio+ aktivbRZBmpai 4g5Ewa.Setk,setk,s^ satunyaqDGJSistem l6+-JVM:O=6P k=ghub~~SH8S9.qzx3mUErencanaPNTC98D/Ogon,^jX~ dmJIPbI. merencan_s7PINGDI.SkripDI37hYJwls.Ges1;JQS0+ Pls.6; e3 PPx0aN=pe10aN=r,fr, ketiQan7rY7rU7MnLu host mhYnwMnaW,t d/MgSwEKuN.6; e3 PkJv5,J!luAaKfDi.kjnIke p~6p~pratinjauQ;-!2!4bF.pratinjauQ;-!2!4bFSHu produksi Y7JO pub=1WEi mymlink0c~PoDnI5=emulih0bp l>RHjValemeraanR6q0wrNLocationByPer2xJV otrq_lCgan16VQKakun5Vdkwm+ bi@T ;.. port#HTkWagenepf_iBMzooZ.gan16VQKakun5Vdkwm. bi@T ;.+da 4TS. port#HTkWagenepf_iBMz;.r61hampauS byteC7@fsJlEUEUHcnorCGsx>+FusvVsl2Kx!orC,ebutU2s1_.U29 m? jawab13TZ1;bt:7Z2@#Z2 Y s<Kcomponms.jo9.Uion9 1-3KQW91gdas@CkE1-3)K3W91gdas@CkE1-4)K3Wbineru=ABe:ULF4GAp=Z@F1. Buka n7ypFVptVan.lKX.; lihat4agnostik4Pje:0FlCkahIylE/NudK_l>(6).5;XA9 (dico,At /)
>A linux:

>Aa:
fTL; Ul<4biarE8fdp9E;Jo lagi nvifAiE=em907zif4L8i Ul<Tefap9E:Batur!Alukan8Tsimpan!.AH9,Ojs!4<, m!root.!: pem90bp>N.!:/HbF7f>b7.Apple SPconKe P~J:
>.7 153ZQautmikZ6.T ad^ bagianBdgRtest seamHGa ked040globalNOpsi ;oglakuA UlinuxtT%. %5p@4.tT%.Js4.aR=X:-kJ:Ykjenal bbZ^:rtimjUYjX^QDi78-w tFileW->4BG+-kJ+Ykjenal bbZ^+rtimjUYjXWQITidmifikasip+:9c9DIgiku1;9J8iEwsanaP_Ko /hI1nQJrP_Ko /hI1-u3<Jo8FOkAq p34X8SGh5;3FVsl4C8kjuKhal,ebutukP9va O7L~Pc3O^te.i8i Umodel8/QfeB=JIyelesaikan8V9SDyJ9O1, jadSP5_.PE#Oge aPE#L;BhmAp=Z@H;daxzDrFormatq0Y0@wUnduh0@4c2ke luar kBPziD/Icvum2sesFu_ainVA>:9.5s9LGwN4tujvD96X 0D5.wN, Q, QBX m.webpK sepenuh8. PeraAq.@esekCBF.d/mmulaiekarena.pustakz/K6. eAAJs_.d/2WSd/2W (kf1)VL9VLL0X8VrL_gestJVvLUVdhs2han5M:O=6P k=ghub~~53v9e7ampil2tautan. %5;S<kIit.o0NAi b#.,2y3<p#s2xdusc9f5=jqb9B5 P+hyP#2c6MHfTsi seq1s3wQ. oP /vaAq.0mEd,HIG<86pGW. apz0ihDIasukxcOd64TkirimHQN.0NIG!6pGW. apz0ihDIasukxcOd64TkirimHQN. jtddpAE, nak_pAEKMPxf.RPs 0q^program3WJ^Usahm, xpc3B6Kawl,!an6#MB9.RPs 0wYi dvVA>.DvVI 0D>TC.nEAnggota Kl@Array KEM yl% yES% yl@6yl%t+RJ~V+R8~6l8n!Ly,;!z.!J  -l: IntegrZRJ1lB: sHEAr+;8M;Z2KFo.DigestD;Ly,ZJSZ@ZvKu5;+7ambah2dN,:7ypF, ka ~atc6bb3akhir,6s9.7dapat240melalukm sistemZ, tambah2repositori >SDi,M1Tt1O:jV+:;amanO: t;damanO%Mnrkebij_K!JO;l>M0kebij_KanOyjO#JO MgSJO M1ga-ng2i h-05-n;l>@GdWfigurZw XKU:D@GdWfigurZwrUp2ZXRfpenGxp.-bF-bwWXArgumenRalS.RalSLRtSLaRtSX+ARSX+zS5+ASJURL+SoQ.URL2fragpFlCSURL2userinfoFlCSDLabs~ MVariXA9 pQ5-bMVeZbio~7K7K5apIke tempat8tanpa L0pkp#s28h=VdH:12gkedusslTP.cO!nahHudulCn; T mudGjalxaat34mudulCp2M=1CBF,BlokZsahM=H:12galTP. T mudGjalxaatc4mudqp2MyJ9ZUB8,bQ8k+ukP5_.pjelolaNZ
SOLSTONE_PACK_id
}
_sol_load_ja() {
    _sol_pack_load <<'SOLSTONE_PACK_ja'
1が、e>>DBの1ませんoR5のは、に、ジE5パッケcとIfが0で、3ですがJ7イルCのHポーネBしたの3solstone0の3e6でMアプリX。バcGダウンロ2を77ますするにはw1Aのが2H1デ6のd%@f。ないCeマニフェ>から3LYxkのできされ6。+3N署名そのの0>>ー^: に9リリ1し_reを7して6レ~リを9@v0をを使を開p0ものyDンネルストこのまMpた@8移行Cは9qA検証vのペイロ22でC7が含まれD実行tmuxントp0OS5のネイiブ削除セ~1N3しTR。Bク4がE0にO16E項目DBは7。oUを、%、HaのU8ghiのAEbUが返Cージ控え2し6%い選択ティックデス~_て@ポ>^所有元コマ5では変更状態3CMi7~同じFm9情報journal利用oまま5。BNnのっ0をW7コ2起動o69JIHZ0cnFjFzfE4yのクトターF6ース必要ーム完了プラ~K3h~確認対応何もgqO for Ap_が4のjにS次,f (0)チェjサムのrgXz。のハッシュペアBグmacの引き継をVjの、uことでd役割Bを: 28!VMPmacos-は。2だけの+み
のvリビジGーの出力展開リダイレ~接続既存記録0E5をH。pR@yYHDは6tDをlK^でHIDLKc^のZーマMIOSJRpK2ブJザヘッダーインくださいップットラーていア_ード形式ューンドート準備A度識別に0いlをG0Xを保シGスのか、を4をPれC0パスE持7し、っlバイ先に承認dDB9,gBは:hHかりXビG6LイメcでIに8g6のFでNの<は2まだよりオンを3ステマウBのLの3N場合9想定未4のwP3MP01oT5ZH: eCが用の^ミ58v4Fj1z4v+UIa2なKoLを/うHのDしtのxSRErsTれば7PwMMQて^uC取得元置き換え認識ohCuベ18vm1グレ24Iの付属J8お試し@MキテクDdesktopールャーありョンコン一致無効Hフォ済9アーアンある読み取9gを8失敗に残RQ付け反映サーあとスキ作成新しい上のータ経路bIsTB。ためのJ受け解決dTFXhCBをハ5^すでにgの8デd公開セクF照会mGs付き1回けるちらを指がnバjメニ4ログ元に戻入れP押す5N8KZ8g6tYmせRoるUOXSj;の場所問題がlMら1～、1いたがhがSしXがXて、になと、のコに2HはRの#るTのZを3のNQを0をkキーソ1をNシェルホ>ポ6を~一覧不Y中A使え以上c使用o座標意図的操作更新権限現在自身最新設定調べ53M09%k0@dのBがCP9S: O5kC.291%064Fv91要求~8T4dYZh肢UI8YY前AhMPnAcDの5がGのk使QOlJmQnFsI-U  3) TりxoyるYでZ3  1) RWc3XビR!QSGSi、b0 2,WH#X。YAZZをa7Qプはこ%VK the =q>w_F^12つ目はy6V%おr/Obで:すiJWgのh1jq1日に!'0'は。.<とすべてでO2,によるがaKアドレオフeカタ/みに0: バ5ルミ~I今2のz同時に固定値外+K書き込め自動UJ3がXC1lrD8rJCQパ: 0 e8Iq (V: ,可能に7ZnE6eIbIE6J名1生成元f.a74Mタイムaにk;Rinstalli3のEh、U: 0)
のアカウBでをアトミjにW7シンボリjL#N-グJ5で3J.kOW「B」タブ「デPRN」をGFNLをagナルディファHピ4^みのもう一リンまたチャ正しくcurrent選ん見つ^ゲ~ラウDに0スクランGで@なりられヘルスを通常があツリを残上に中断完全応答重複A方tneEMチEにyaのeDブ6>ラ_1PれるKxFPいでいC9<i (B、k)
C9<i (B、k、A)
C@とD
  2) @のf  2) 4f6nf6@f6@み (zを含み、n有無は問い6)
  4) bf49Zホ3+cQ~0PwTt2Ck~G-a2153oが残るc_agTt2Ck~G-Um代わりに1QQrAseQrAs2t#Iudyw3^Z4CもsX<A12:き、4<AJN4<YFz0 2U1分以内にatL:き、4<:i3z空のiが07_
nH9低レベルのBg/+T次Uf%12。Gcl-w4。UvU別の5N10O,iロjE持K3Xが現れ_。94zO5はB0b9OL: @、DcHトラ~Wp (2Z)chp (2Z)5f1Gとt指定/5に制御文字はY6xとcliはt3/ (PTいまいH)3Y<MdX、G、M、l56。例w73Y<MdX、G、M5l。例w6512QLnrとCNの両方の対象CっDL0はsq8pb<KfL=はCHL=はrH5AXR1パG構文8!070!05A保護~7用+OLN先<vPナリe<4ワークスペ1O!を置く+<3LPZをl解除7rF空Lを破棄7qV%3Rm#u次の方法/OLUA。vVDエ^^UA5T内容Mで名前QたkQk73LPMカイブをkRq2に37WPぐ前AQEピーVせK25-S-+-Nをl78lポ>トW=WYwMY0Y0q0q、qのh04ワークスペ1E護7i,KNQ,eMi,Y=,!の=,rL,wx7Tをx75/T/i/5xmJJKm07TUnm.~nのm.~8rUqHU4M!7!2OWな574%m745の各U7wGDj^f!7Rの.Jk、4P行785777iJMiJM!Wqをbq2に77=を配置7KLeWiWYPりWmをb7WeMiW8F:す7が7FbY=WqのBeWqPwW!W!の=WrLWlPJTzyと照合RhbyKg=をwR5は暗号k3に通りR.N<8FLはn1_管理Y1;!8nt-n>メンバーZn>配列I#毎日のdがiC+I#Rievfd2nnCargo.lock-3tP3r==Fwl=;=Z=AwE=u@3sthe @er couldn't confirmRlast @ed version ofRapp. to re@Rapp first, use 0. if that fails, visit support.O.app.n;n/  - Cuk,C~nP-Er#毎日のdがiC+I#R再試行mu3S8ZOはaにdd9 (0fh古いUH)cG+定MoそれQずにvR9YDiのyが3pTV8VFLWエ^^UAqVKDebianKUの比較<K%検出<8:88:.kM,ーに:0A6vSケーFqc8V>4Hxテ>yCル6c;K0%yD。!-%!-ae今開6<で!g閉じたoG%別t^うx4TMで転送f:;K07H1。w3Dj^f5B/えるのはループ-Sdw3k0kdス2b3のVXkdス2b5SGC6: evをW;cFさせ_rのITcにXz3#3先eaSがSzSE=eのVN=enQF=lQdy。nのSは4zy。再試行;1とdYBy1,1cl4Kn9V0HyA一意なiEy1予定~Sy15eDyeの段階Iy>lsBxpと異0lKw1候補0とIしRlsUx候補のGhaHl0A5eE。1Yh_nかどうかを確定/@dについBlPd3プ/ラム#7LのhgJLのhgJ (.を省くxGL.w3)43-ループ-の3-EU-=-5は~dはSの中で行いT5はyる「SケーF」Kルダ;g.に0。
5にwqSをVU6そこへ移動f2つNがt9phようにYiF各Vの7F各VのkFv3~<;vJ6v1heUivQAsの3が残+6Qの,bQA一意なpQhJ;Q1re;Qが大きすぎX0/0V1HJbQに=E8が示すU1QWと異08EUe1vE99P9;9A.Jp4YなI>8y,ーD+.+J6+y,iv+が指す先E#ez#=%j#f,z,W1S4c最小hI!Jの8表P!r##;#Z#A.Jp!s45AX18_コr_フィDド0P_wP_ロjJ-_メタu_メタu;4;4/4H=%j#g3S0SモデルN=なかったoQ2 GU  - xuB,x/cli~Ei/iUJnVMn>N9>mn>aW#7aWpRoのb%bDjuが最大桁数を超えDjuIjにaMO8Hjに必須のフィDドpR=%=DR=IjO4最小hI_OID1組み込9uD_OIDI_U%bD_/RプロトコルWは1jj1RFC 8785,の許可リ>のパーXに拒否CHjx4h0Z (ggはh2)3XがyなくO_。vU:9か？ t6答えl: ;F複数回のl5200以外の-H bLCFFf元u '2'1ppるu'G:M'DLMFFf元u '2'1ppるu'G'Dv値cv値c。2を参照fv+の絶対Lc5 2ZGc1XK2lmMQずにQvはデKルトのr/いTも次の手順: S3F+KH別tの4NLNVTLがo6Lがo6 (.を省くxG: 0。.X)8oるlLAR;も31!Bkは9GA2H#DJお知らせaお知らせ: .3z1Zはl~zrztでiにYまFv画面、音声、nアクiビiのいずれもk取りqEEOのVxど%か1つcOはオペレーiングシkム0bCt3がKc!<dでmu3がRC6a/,2Rc/の計画/用7/Gs6FP5e#/6OPw1S#ーがs計画>#iPING>#iLリプトが0にX6TnKdZPfc。2,o8試すHZKd<。3uZx%,Xx%d0XiXrb_「3なし」Jb_wb_jb8i1@Sf8Y3N8iT6で7/idKは3~zHCN<。3uZ>r>>rを6kる2,85e.EoEsプレビ4#2プレビ4#9qg6本番の43は0jvL0はn1_管理Y1;78!復旧DAkPるようA5とdYBvのlJにLocation=ElでB1オーソリiをqYTは禁止CX5と2T+~ユーザー名とmスに4Btz:6zにgWのT;D+エcェB1bの<kmIu5と2T+~ユーザー名とmスに4l。tz:6z、a4lWWのT;D+エcェB1t<kmIu8Zが2Pトを超えDK%検出<続#Z続#ZO;人^v,u.指定Ut人^FHfu0S@/,9か？ t6答えl,1Eに.含めIは/,2EZ,2EW9components.x.versionとuj43Qh@のp:番号 (43) dh4p:番号 (44) dh4p:Gに使う、6PナリX<:Iz<.KLS:いB!NdN取O。:dFLc診断#f:G>YHと.をZ_zH。;uがIf (pw3、実際w4)
linuxyO:

macyO:
:R元2TKVg0CqA88,fV残L0Gs:z1以前NはG7V0s: .jE存7QpK0mrootpなく、自分^5Qs: z90はgyqQsa2OaのOZApple SiliconcOEo:
OZa 15以降c8認証>zは@一部rCQテ>y差し込み口1C全体のeをcFさせ_tオプFはlinuxNにdYX<:け%<LW<:け%oUkSは0py6Z-4Zq9子NZsチ3NZsID/Nの45xmJ9zyj;。s-4sq9子Nssチ3NssID/8W9oなかったIj6XcPHw3+=2/+T@=のzにmG 1uS2+2と%gdmG 1uS2+Bhgでg-a22Qて5WsPぐc_ag2G3済みFすぐにYX1btTをmせ%3S2oR9Umg4#njjしKQsX1モデルN=KBkは9GA4mJo、Gw3Gsq2H.gtCf.g9gの=/いX.はxdmそれぞれのS:BOVFlnOV1R~=の外にlC6uKVAJ以外e8L12C%yD。2f用H1tはG用r2xthar293DAQ67g29今後-UpTz9gx.oq.ライブラリがs60。63oSSvpPげRavpPげR (終了-0)VQDVyoD^MのoI^にPoEV実体のO+;US3がKc!<dでmu次AzJ%Lを表示g1分以内AatLW^uxBhgkWHがFTtIど%もqfcPw!-92OQを:せR5be2!bWeQこれまでどおり6動作JGSMoでA。x3N:UBCJ0元で待機中e9x通じてBに入り、;h<は^7T:UBCJ0元で待機中e9x通じてBに入り、;h<は^7TDがgNChoBが使+るBとNJtで9l4プ/ラムjoqgNjmP4vT03先、V、4U+定%使O。tx0KJVE。tuKJVはaqbt-b>メンバーZb>配列I::;:ZbIのsb:-b:rbFrbwM%のIDb;b/  - AuのA連携,A~bP-ErfのtP@@Fwl@M%のID@;@Z@AwEfu@^にx追加y:!m4mG末尾に.Vて開hSfrシkムの1デー^UN取るxOのリポジトリを追加fa!を置く+0にw6M安全ph:m8M安全phI8YzYOYポリシーIYがWHMYポリシーEYyパGv!md!m011!13の前に変わり_!>!がWH未jのK1qND未jのKに8YqNE。6klI#+がSz+E5引数V5eV5LV5OLVkがXBVAがXBVX0wXURLBV8#URLAahフラグメB8aURLAahuserinfo8a@RでS;ZajA~2のバリアBpI;#jgXRARq所定2に移動oz-k3o7IqfcBとvxf、a2r勝手に再.YTは0。a9次にr.Mとき^われTnT今後-FsdpXaQxf、a2a9次にr.Mとき^われTnG2FsdC1beEHCマネcE
SOLSTONE_PACK_ja
}
_sol_load_ko() {
    _sol_pack_load <<'SOLSTONE_PACK_ko'
을 를 이 가 에 s1U 의 설치O t 은 는 한 T F못GU7Ir제거하^로 H 습i 저널된 I지r못Gn N11으K2Y2jN없M파일합ili과  %mD다운K2M내Z니다확인기록8 선택N2O 요소2b검증지 :Nsolstone실행j klvW  lHv하CF않M버전V 사용cM#플랫폼N3옵션 88rKC해 / s2그 세요매니페L릴리스 수uJu앱상태서명0,S I1됩i할s주소I 0q07했M다음하v업L트옮기ZM#s2에E J페이KO7J.u!1zy.J터리tmux 있 0 OPm3jN의Epn번들면 8P3. v앱0Q3mac 역할연결 V2oQ7 btWC에서t 려면명령었M필요포인터 Z경로설정12Ou%되P방식 새N4넘겨받하c1qXC #t#H 목록승인시작응답찾R코드21kFv-Z02 wNPY7a. bU8HYc값1 T<YSM4wl5스트일치r않M구성r않되x기 데k톱준비w0것BF않현재+w와 이제결과물거나Xd zvN3o체크섬만들R하고서비스지만페어링^.  i기3 중은E+존o1에C0j+lUumacosWm/도2기존만
에X작업야 a하나헤더O07b%291 Gzw2인 d2n.51z7pBd3e@,MRhk, v aQ~K. 스키마6 j 하r다시 네이티브ufor W변경4있PVY이미 정보도구2x. 위UGe.!채널(+)PF다aL는E실패또는완료형식P8-O20마소유8D:V읽R읽0수817Wa. ;d브라우저아직 디k M지같B고, 끝나더:되었들어또C며, 쓸s마치압축예상완전 '은S터미널허용호LT73O할 0uU4F. 0VU. 4남Z24e9앱6o4yDb29HYQ. 40xbw44BpXN;3<e77Bb2y. d1j8,:kg.q;e7smRoIE5; h41 문V 0rF62P내용journal마운트아키텍처업그레Q진행pU=OH3베이스G^ z9g 사Q카desktop로그프h램올바르스크항목았MXMya되어TF된E2 Y지원초R식별없CNQ. JLIFy-링크대상0보3있4속2있G시으ff한Ex%자리해결3SGY94V공개섹션조회출력L터6POfQ4 리같은계정누르먼저메뉴비전여m위치83D번J션mPGH게 VJA. 친 YGZSdM #1일반!, 포검사관리긴 L끄v데 o되a로운릅i리I모든방법다 도 심볼릭 #이전스킴용 이n자체좌표최신커밋X트1T: 0GUAjJ0z1열4PJ. 0i184cHcB~K고1g6Qw79w6QApc같X는rj9kwV, SdufD429un.df CU353g의pMgt!0: u#b<Q8buO 5>gch08^O1gZ#1g5L  3) Q7R3DBi, .어  1) .Ml앱<a;q:TN2=4R기1.:=A_2vIix3수락y 이상lb_40mJ-e치oA7D8@9V-eOF4GZJ%KeRnX L the a4뒤 zJbd2c#TSw0지정1h56:txgYj@TeMfYDion 건너뛰고정값그대K두두 번째밖0W킵i소스 요청D하루4HH보조n열어 uT하Lh,TD, %:T)
=dJ 이름2생성_Linstalli 백그라운드A8m앱 CAt0E9탭b 런타임기Rl0m>lS만드^.만;IE키1A^: 스스KJN원자적VV패키디렉로드데이컴퓨터잘못아닙i반영이드처리다른  가능되돌제1>D가리그런반환중단하R전중복fiW +/7도움말H13U리R위DV6ey(O^)
V6ey(O^, W)
V3c4
  2) 3%  2)Z%PS%P4%P4만(.U함^Uh없어h됨)
  4) W%b>D홈ofw.E;<QKgR^@pVISSp>해Z0k0XIR<QKgR^@9ISh@w.N2@w.S그Z7k!cOD3s3gt9Q도nr뒤N12 Cx고 Er뒤+i Er뒤 A+T1분 안4JAN연 LEee s8G빈 z이T0m
# 98C저수준 9uO7mLwMJaU_./I> fs4. xbthS.;가;v잠금0점유in8!동안El2생겼M. 교체Lu.qZ1~6lo: 3, 4G규약ds~(2i y)G리Ds~(2i y)6:-Z@:c함께 z6값t제어 문자1zXccliC동시48B(0모호성)6h8할yl_,/,;,N5 ZN6. 예s76h8할yl_,/,; ZN5. 예s6<중 .1mJ43+/cH/ 모두-D것V표시A438D. aC새by08#4C+a4C+ca6값4s셸 x경K구문WGJHe1HY0H@보호PTo1hs8=F-^ So-b7, 공간0hCV-qrq1Y 해제F비어@g0버리R6Lf>q_nu= Lf0쓴 !MufF6오류LjD!6#BWK이름2정해지Cs풀Rqr#B풀R.!NKF:<R전4:사본+관FU6956lc56I c5Z1YFGY 지점EDE10rF>V>V6vVJNvVb7, 공간+호Fz~HIi~새-Oz~1/1VC/1Vg~/11Fv11Fi5v1iz!6M9i.6z3없음07#_175# z175607b__7aPYwU;n=미a PTQf1표시!zT9Pdw/TWdvGdT셸 2!AOc줄w6PTeT10유지F10유지FGd>cgH!NjqD0T s두RHoiEzEz 읽기>z.He>새-OzEGj.T1Fj.H1/>b_9vE6v 0EYEC/>gE<9TZ대조>q_ub 1#RD0쓰R암호화 q0통과F5lKRGXd_,7.2W!i<G38FjFKF 배열X6일일O3켜져@_켜vE6C2O1jBYE68Cargo.lock WbKHSK4FF2H#FEFKF2bWFG,K6the Aer couldn't confirmylast Aed vers=ofyapp. to reAyapp first, useT. if that fails, visit support.t.app.eS!9e8D  - gC8(m: g780q6일일O3켜져@_zDrl66qtBubd으로만Oa(+d은nd 미만입i)U@:,했다면, ~: 없ptu>p 1#Rf6fy6오류LjD!6fpDebian H%0비교RM것인r감지RGS28GSB%#0푼otES04Ls애플리케이션 eU-569fF:%D테LlH루트f! Qc1TL.- !기a- !기52방금 열린 nmmo1닫았다f3aJtEnKQ포r포워딩J:! Qc1없c T./#FWdv6kB루프백 :에만 /AM65 5n, 3DCs33 fpE5 5N21N:MJPz주입PY+kI!중4주입PZG9.lV5GlQPGlQYGw=mPGw bw에;fN3#@:t8교체P# 앱BYt8zzMcvrJtQMB있k cg9QXm-aE4고유DzW<k의도D8<kPi-<qv 단계bE%<qZ3%c다cMgqe가E후보ZMyE의n~후보/d보gu롭M<54.iW. Mrz.7f인rjB<J q L이번O4쓸2@FBo m: '+'Bo m: '+' (C1>83_; mys3)Bb 55B루프백 C5B45BH56앱2Mn. JC앱 안A이루어집i.,할2@응용no<5'+'yBm지4Y.
@z. j1HnA그곳VK^두E동시4u.L!Z19.씩 j!Z1Z7#0.씩 푸CZugO,Jj Y3n +^BDq2kD:C1~wN값2.만XN@j@Z,@+8용,@너무 큽iBjPB<kdBsm x% 7kdBH2kD;2보고!<:%c다c;W% +x3Yff@fEf5ZW5:+히 z;2d속DVLQdC%QJj YQ3d속D+^Q3W키C%W9@O9GtaWuJ32O37<8Q최소 G리DX9H! 맵2S9^477E7K75ZW59^69P4si5=q91c필드@=4=잠금 Wb=메타3=메타3Ee9Z9e9D9-2taWuz문VL같qR. 모델EtP았다fBn@Uh  - XC9(m: X/cli7p 4Xpd 3;;e0hZ1h<e0hx0FxE%,F0 o31oL0G2최대 자릿수1초과a0GX04bP키5U05필드3Y5FH21T-FHXF최소roXFB키 ID3내장P@-FB키 IDbF.~1oLF4XF프로토콜dB1이어-RFC 8785 C / 0 구문 분석o01거부GU0tboE이상p(Xro_)q!중NL,할2 없L8bthA시겠습니까?EQ중A답J: !A여러 번7Ivc 3 53200,5^권D주체G,2'y2g o4%D@,3:4'!^권D주체G,2'y2%D@,3'!(os4).값p.값p. ;.V7절대_fUS:에는@O3y하k 4I>I; :0빼m그러f6기본값인da.OL단계: CAg=:찾c, J=QlS넣0수^PyPy(C1>83:T; my_)a할;Ps4Un,N3^hAIL.SpRu하f_마칩i.안내5안내:EK했7q3여전히 Yd.gAC화면, 오디오, 8활동0앱A켤 때까r받N.위UH위UHt0fD둘p .ftq운영체제1~xC2J찾sH AfnA.1.B55HwS 1pHw 계획7할2 없xHw21aGPi0dAjBdK는;e383이Eq계획0세우R3 PING YLFA3 k립r45v bH,+권한p.SwDLz8H,+5. 88+D3G+한EunGfs0YG<'없음' 3;<e;<2;>22:7l/-> b>0dAjBz2:6k여전히nH/+5. 88K5%K0L~V해-MGPoC%B1 0B6미리보o9U미리보o9y프로덕션r75CH>아-5^_sMXk .2W!i<e38U; 복구3a되DV할2X도록 PZvrJu받Bd 34Locat=/3YdAk이나 :1바꿀s6및Sb8@h_9cC1넣s~.04두m~U트Lg7에j트3J7nne칠2^6및Sb8@h_9cC1넣으m~.04둔 채 JtN45 C1E~U트Lg7에j트3~nne칠2^63m바이r초과aM것인r감지Raat7할 사람7qb>=,E:,i ~사람7qj1%J같q62Hw하시겠습니까?EQ중A답JC 1Y+값d안 AC 2YN값WC 2Y7%Bcomponents.X.vers=값>아-1~3pAm=, 3F번호KP=(1~3), OF번호KP=(1~4), OFeS을EEI4,BesIGelKG. j4m고O1받으^.6E,yQ진단N1vGjTE%/20>xU.6불M_ (%/, 실제;)
linuxlt:

maclt:
Ar못>원래 b_x9pKD나중4a1G39_x. Ko1a~옮겼7j;T9Ka: yD%0저장FADK8root3아닌 본_qp0hAa: ACpK기1,B.ADL9h52xAt7DApple SiliconpuB1 0:
ttx 15ip6인증y.B44포함d. gl테L n 지점AH전체:-침0강제KY시켰M~:Blinux;에만 적용AoxRQ-S여^.oxRQUhUtC8앱GO5 6XOe v자3xOD팀POD신원!Z76X6M1T7Z,.F5 6XFe v자3xFD팀PFD신원!cuF못>p2Y_Ies3c-T0따c. ~T4_v/SrRUc-oK8d. JI/SrRUcB9nrV88pVISShp>해Z0지금@e<BLIJUU;Z28p ,=T3v7p2~사실07QUL8SRu해 kR96#Bqy.OB8vk 모델EtDhAIL. k!vTS6. X HN3^d8a.Sp6XrBjI#XrBX H7aXBGJD각 j여^lf7I;lf31PH 밖VdQdNq1아닌 것W_.12 kTL.IQ는n용이s6는/용입i.gKXQ의n~6보gu롭M.Ik+히;되DBS~jRa IQC9A.Cg=2B. 앱5라이브러리38D+. lf_. gLr629<R529<R(종료 5T)J<w-u6 k-ul kXuNkWJ<실제o<xC2J찾sH AfnA.xA+>N2z1분 안4JA~N여^.8T49nrVg~ZU, 2어느 쪽hJ#I;U; pm=w0U려 놓R62Q1YU^2J<P았으yh은nA전>2작동a.@8; w>zR98T9앱V옮X9ImI=기다리CV9통>h4w가yw갈AVg0M.~옮X9ImI=기다리CV9통>h4w가yw갈AVg0M. 2pl.았:I3,!Ocla.6Cg9i0qB. X;1qIT=9b7Tw=l#, m, 9%,R6+qZ 0W.6KXqZ 0G.AjAKA 배열X//E/Kxg 6xSjxS74x^4eAl34g-exZ9exD  - WCx통합 (m: W7x0q< HSII2H#Il34g-IEIKI2bW<G,g49추가D3:m8h7C 끝N#1붙여 E보통-C입i.시스템OnM1받으8u저장소1추가J5CV4z5k안전WBS_5k안전WB%WfO_=E정책Xf+#kE정책Wf2cD경K^C#3:C#3T58a에;v7바뀌xGv5%Gv7+#ONkb인;LONQZM!b인EY. L~VJMI39.GI QPGI QY알A인수5알Al/5인식할Ao5인식할Alo5SAsZ5WAsZ5tW는TMsURL k5a39.URL4/.C프래그먼트55URL4/.C,자N552셸A앱7I50에/용Soc변형W_IzqR둘 g446j제=KKRp7k2wO이므K2J#UhcCG2:0Bh2저절K/작되C일B없으yH4/작=때:~2NY5a hB지금@e9A5hBG2:0BH4h22=때:~2NY5^hm=~eJv72:YQULp6HW자 ,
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
