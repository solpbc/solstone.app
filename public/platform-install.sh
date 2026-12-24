#!/bin/sh
{
# SPDX-License-Identifier: AGPL-3.0-only
# Copyright (c) 2026 sol pbc


INSTALLER_REVISION=29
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
                printf 'DEBIAN_FRONTEND=noninteractive'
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
activate_app_profile() {
    profile=/usr/share/solstone-linux/apparmor/$1
    active=/etc/apparmor.d/$1
    [ -f "$profile" ] && [ -x /usr/sbin/apparmor_parser ] &&
        [ -f /etc/apparmor.d/abi/4.0 ] &&
        [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ] || return 0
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
    EMBEDDED_PKG_HELPER_SHA256="2ec94ec2c921f67c48ee99496242c85cdca06cb977b23c581ac957f9f4518ce3"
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
    [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] || return 1
    if ! command -v loginctl >/dev/null 2>&1; then
        return 0
    fi
    disp_val=$(loginctl show-user "$(id -un)" -p Display --value 2>/dev/null)
    ret=$?
    if [ "$ret" -ne 0 ] || [ -z "$disp_val" ]; then
        return 0
    fi
    return 1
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
                log_info "$(solstone_msg 373)"
            fi
            log_info "$(solstone_msg 18 "$fj_cmd" "open /app/network/")"
        else
            log_info "$(solstone_msg 152 "$fj_cmd" "open /init")"
            if [ -n "$fj_port" ]; then
                log_info "$(solstone_msg 155 "SSH")"
                log_info "  ssh -N -L ${fj_port}:127.0.0.1:${fj_port} -L 7659:127.0.0.1:7659 YOUR_LOGIN@JOURNAL_COMPUTER"
                log_info "$(solstone_msg 333 "YOUR_LOGIN" "JOURNAL_COMPUTER" "SSH")"
                log_info "$(solstone_msg 413 "$fj_cmd" "open /init --print-url")"
            fi
            log_info "$(solstone_msg 19 "$fj_cmd" "open /app/network/ --print-url")"
        fi
    else
        if [ -z "$fj_port" ]; then
            log_info "$(solstone_msg 447 "/init" "http://localhost:5015/init")"
            return 0
        fi
        log_info "$(solstone_msg 153 "$fj_url" "/init")"
        if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
            if ! xdg-open "$fj_url/init" </dev/null >/dev/null 2>&1; then
                log_info "$(solstone_msg 372)"
            fi
        else
            log_info "$(solstone_msg 155 "SSH")"
            log_info "  ssh -N -L ${fj_port}:127.0.0.1:${fj_port} -L 7659:127.0.0.1:7659 YOUR_LOGIN@JOURNAL_COMPUTER"
            log_info "$(solstone_msg 334 "YOUR_LOGIN" "JOURNAL_COMPUTER" "SSH" "$fj_url" "/init")"
        fi
        log_info "$(solstone_msg 17 "$fj_url" "/app/network/")"
    fi
    case " ${REPORT_COMPONENTS:-$SELECTED_COMPONENTS} " in
        *" desktop "*)
            [ "${HEADLESS_FRESH_MOVE:-0}" -eq 1 ] || log_info "$(solstone_msg 295)"
            ;;
        *)
            if [ "${HEADLESS_FRESH_MOVE:-0}" -eq 0 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && [ -d "${SCRATCH_DIR}/manifest/components/desktop/arches/${HOST_ARCH}" ]; then
                log_info "$(solstone_msg 446)"
                log_info "  curl -fsSL https://solstone.app/install.sh | sh -s -- --components desktop"
                log_info "$(solstone_msg 412)"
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
            add_notice "$(solstone_msg 485 "$eau_off")"
            ;;
        *)
            add_notice "$(solstone_msg 487 "$eau_off")"
            ;;
    esac
}

point_package_route_at_repository() {
    [ "$HOST_OS" = linux ] && [ -n "$PACKAGE_SELECTED_COMPONENTS" ] || return 0
    ppr_etc=/etc
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_ETC_ROOT:-}" ]; then ppr_etc="$SOLSTONE_ETC_ROOT"; fi
    grep -rqsF 'updates.solstone.app/linux/' "$ppr_etc/apt/sources.list" "$ppr_etc/apt/sources.list.d" \
        "$ppr_etc/yum.repos.d" "$ppr_etc/zypp/repos.d" && return 0
    log_info "$(solstone_msg 448 "solstone.app/install#linux-packages")"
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
    log_info "$(solstone_msg 282)"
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
            message="$(solstone_msg 330 "$message")"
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
            message="$(solstone_msg 415 "$message" "$mr_receipt")"
        elif [ "$NATIVE_COMMITTED" -eq 1 ]; then
            message="$(solstone_msg 488 "$message" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "install.sh")"
        else
            mr_lead="$(solstone_msg 291)"
            [ "$code" != interrupted ] || mr_lead="$(solstone_msg 337)"
            message="$(solstone_msg 417 "$message" "${JOURNAL_PREFIX:-$OPT_PREFIX}" "$mr_lead" "install.sh")"
        fi
        NATIVE_ATTEMPTED=0
    fi
    if [ "$status" != success ] && [ "$NATIVE_ATTEMPTED" -eq 1 ]; then
        rx_then="$(solstone_msg 292)"
        [ "$code" != interrupted ] || rx_then="$(solstone_msg 338)"
        if [ "$NATIVE_COMMITTED" -eq 1 ]; then
            message="$(solstone_msg 389 "$message" "install.sh")"
        elif ! journal_tree_shape_present; then
            message="$(solstone_msg 392 "$message" "$rx_then" "install.sh")"
        else
            if [ "$code" = interrupted ]; then rx_lead="$(solstone_msg 337)"; else rx_lead="$(solstone_msg 291)"; fi
            message="$(solstone_msg 287 "$message" "$rx_lead" "install.sh")"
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
            log_info "$(solstone_msg 325)"
        elif [ "$status" = "success" ]; then
            case "$operation" in
                upgrade) log_info "$(solstone_msg 475)" ;;
                uninstall) log_info "$(solstone_msg 464)" ;;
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
                    log_info "$(solstone_msg 353 "--no-start")"
                elif [ -n "$OPT_NO_START_COMPONENTS" ]; then
                    log_info "$(solstone_msg 353 "--no-start-components $OPT_NO_START_COMPONENTS")"
                fi
                if [ "$OPT_NO_PATH" -eq 0 ] && [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env" ]; then
                    env_command=". \"${XDG_CONFIG_HOME:-$HOME/.config}/solstone/env\""
                    log_info "$(solstone_msg 478 "$env_command")"
                fi
                finish_journal_install
                finish_desktop_install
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
        *) report_exit "refusal" "unsupported-platform" "$(solstone_msg 294 "$u_os")" ;;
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
        report_exit "refusal" "unsupported-arch" "$(solstone_msg 365)"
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
        neither) rmp_found="$(solstone_msg 481)" ;;
        *) rmp_found="$(solstone_msg 482)" ;;
    esac
    report_exit "refusal" "$rmp_code" "$(solstone_msg 23 "$rmp_missing" "$rmp_found" "$rmp_purpose" "$(install_hint "$rmp_package" "$(os_release_path)")")"
}

detect_fetch_tool() {
    if command -v curl >/dev/null 2>&1; then
        FETCH_TOOL="curl"
    elif command -v wget >/dev/null 2>&1; then
        FETCH_TOOL="wget"
    else
        _sol_neither="$(solstone_msg 281)"
        refuse_missing_prerequisite "missing-fetch-tool" neither "$(solstone_msg 286 "$_sol_neither" "curl" "wget")" curl "$(solstone_msg 293)"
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
        || macos_refuse unsupported-platform "$(solstone_msg 255)"
    mac_major=${mac_version%%.*}
    case "$mac_major" in ""|*[!0-9]*) macos_refuse unsupported-platform "$(solstone_msg 256 "$mac_version")" ;; esac
    [ "$mac_major" -ge 15 ] \
        || macos_refuse unsupported-platform "$(solstone_msg 367)"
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
        *) macos_refuse unknown-component "$(solstone_msg 470 "$1")" ;;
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
            || macos_refuse signature-invalid "$(solstone_msg 381 "$MAC_COMPONENT_NAME")"
    else
        "$MACOS_CODESIGN" --verify --strict --deep --verbose=2 "$mva_path" >/dev/null 2>&1 \
            || macos_refuse signature-invalid "$(solstone_msg 375 "$MAC_COMPONENT_NAME")"
    fi
    mva_details="${SCRATCH_DIR}/codesign-details.$$"
    "$MACOS_CODESIGN" -dvvv "$mva_path" >"$mva_details" 2>&1 \
        || macos_refuse_app signature-invalid \
            "$(solstone_msg 378 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 384 "$MAC_COMPONENT_NAME")"
    grep -Fqx "Identifier=$mva_id" "$mva_details" \
        || macos_refuse_app identity-mismatch \
            "$(solstone_msg 376 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 382 "$MAC_COMPONENT_NAME")"
    grep -Fqx "TeamIdentifier=$MAC_COMPONENT_TEAM" "$mva_details" \
        || macos_refuse_app identity-mismatch \
            "$(solstone_msg 377 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 383 "$MAC_COMPONENT_NAME")"
    "$MACOS_SPCTL" --assess --type execute --verbose=2 "$mva_path" >/dev/null 2>&1 \
        || macos_refuse_app notarization-invalid \
            "$(solstone_msg 252 "$MAC_COMPONENT_NAME")" \
            "$(solstone_msg 254 "$MAC_COMPONENT_NAME")"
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
            *) macos_refuse redirect-refused "$(solstone_msg 397)" ;;
        esac
    else
        case "$mfd_location" in
            "https://updates.solstone.app/${mfd_channel}/"*.dmg) ;;
            *) macos_refuse redirect-refused "$(solstone_msg 397)" ;;
        esac
    fi
    case "$mfd_location" in *'?'*|*'#'*|*'@'*) macos_refuse redirect-refused "$(solstone_msg 396)" ;; esac
    mfd_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 1 --max-redirs 0 \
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
        || macos_refuse signature-invalid "$(solstone_msg 379 "$MAC_COMPONENT_NAME")"
    "$MACOS_SPCTL" --assess --type open --context context:primary-signature --verbose=2 "$mic_dmg" >/dev/null 2>&1 \
        || macos_refuse notarization-invalid "$(solstone_msg 253 "$MAC_COMPONENT_NAME")"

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
        macos_refuse install-conflict "$(solstone_msg 483 "$MAC_COMPONENT_NAME")"
    fi
    rmdir "$mic_stage_root" 2>/dev/null || true
    MACOS_STAGE_ROOT=""
    if ! "$MACOS_HDIUTIL" detach "$mic_mount" -quiet >/dev/null 2>&1; then
        log_info "$(solstone_msg 289 "$MAC_COMPONENT_NAME")"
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
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 356 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 3 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 4 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 7 > /dev/tty)
    mac_tries=0
    while :; do
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 345 "Enter" > /dev/tty)
        read -r mac_choice < /dev/tty \
            || macos_refuse invalid-selection "$(solstone_msg 283)"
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
        macos_refuse unsupported-option "$(solstone_msg 394)"
    fi
    if [ "$OPT_UPGRADE" -eq 1 ]; then
        macos_refuse app-updates-in-app "$(solstone_msg 395)"
    fi
    if [ "$OPT_UNINSTALL" -eq 1 ]; then
        macos_refuse unsupported-option "$(solstone_msg 393)"
    fi
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] || [ "$OPT_PREFIX_EXPLICIT" -eq 1 ] || [ "$OPT_ORIGIN_EXPLICIT" -eq 1 ] \
        || [ "$OPT_NO_START" -eq 1 ] || [ "$OPT_NO_PATH" -eq 1 ] || [ "$OPT_NO_AUTO_UPDATE" -eq 1 ] \
        || [ "$OPT_CONFIRM_PACKAGE_COMMAND" -eq 1 ] || [ -n "$OPT_NO_START_COMPONENTS" ]; then
        macos_refuse unsupported-option "$(solstone_msg 371)"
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
                case "$mac_component" in journal|app) ;; *) macos_refuse unknown-component "$(solstone_msg 470 "$mac_component")" ;; esac
                case " $SELECTED_COMPONENTS " in *" $mac_component "*) ;; *) SELECTED_COMPONENTS="${SELECTED_COMPONENTS}${SELECTED_COMPONENTS:+ }${mac_component}" ;; esac
            done
            [ -n "$SELECTED_COMPONENTS" ] || macos_refuse missing-value "$(solstone_msg 277 "--components")"
            ;;
    esac
    REPORT_COMPONENTS="$SELECTED_COMPONENTS"
    for mac_component in $SELECTED_COMPONENTS; do
        macos_install_component "$mac_component"
    done
    if [ "$OPT_DRY_RUN" -eq 1 ]; then
        macos_report_exit success dry-run-completed "$(solstone_msg 326)"
    fi
    macos_report_exit success installed "$(solstone_msg 350)"
}

validate_url_security() {
    u="$1"
    case "$u" in
        *@*)
            report_exit "refusal" "url-userinfo" "$(solstone_msg 477 "$u")"
            ;;
    esac

    case "$u" in
        *#*)
            report_exit "refusal" "url-fragment" "$(solstone_msg 476 "$u")"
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
            report_exit "refusal" "url-security-invalid" "$(solstone_msg 474 "$u")"
            ;;
    esac
}

validate_origin() {
    case "$OPT_ORIGIN" in
        *@*)
            report_exit "refusal" "url-userinfo" "$(solstone_msg 477 "$OPT_ORIGIN")"
            ;;
        *#*)
            report_exit "refusal" "url-fragment" "$(solstone_msg 476 "$OPT_ORIGIN")"
            ;;
        https://updates.solstone.app)
            return 0
            ;;
        http://127.0.0.1:*)
            if [ "$TEST_SEAM" -ne 1 ]; then
                report_exit "refusal" "origin-invalid" "$(solstone_msg 327 "https://updates.solstone.app")"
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
            report_exit "refusal" "url-insecure" "$(solstone_msg 296 "$OPT_ORIGIN")"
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
        report_exit "refusal" "schema-invalid" "$(solstone_msg 269)"
    fi
    if [ "$vci_schema" = "1" ]; then
        if [ -f "${vci_manifest_dir}/catalogue_revision" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 342 "catalogue_revision")"
        fi
        if ! is_bare_coordinate "$vci_version"; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 268)"
        fi
        if [ "$vci_version" != "$vci_resolved" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 267)"
        fi
    elif [ "$vci_schema" = "2" ]; then
        if [ ! -f "${vci_manifest_dir}/catalogue_revision" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 343 "catalogue_revision")"
        fi
        vci_rev=$(cat "${vci_manifest_dir}/catalogue_revision")
        case "$vci_rev" in
            ""|0|0*|*[!0123456789]*)
                report_exit "refusal" "schema-invalid" "$(solstone_msg 259 "catalogue_revision")"
                ;;
        esac
        if [ "${#vci_rev}" -gt 20 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 258 "catalogue_revision")"
        fi
        if ! is_canonical_version "$vci_version"; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 268)"
        fi
        vci_journal_ver=$(cat "${vci_manifest_dir}/components/journal/version" 2>/dev/null || true)
        if [ "$vci_version" != "$vci_journal_ver" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 344)"
        fi
        vci_derived="${vci_version}-r${vci_rev}"
        if [ "$vci_derived" != "$vci_resolved" ]; then
            report_exit "refusal" "release-coherence" "$(solstone_msg 257)"
        fi
    else
        report_exit "refusal" "schema-invalid" "$(solstone_msg 473 "schema_version" "$vci_schema")"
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
    case "$OPT_PREFIX" in /*) ;; *) report_exit refusal prefix-invalid "$(solstone_msg 279 "--prefix")" ;; esac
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
            report_exit "refusal" "schema-invalid" "$(solstone_msg 261 "$required_scalar")"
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
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 263)" ;;
    esac
    if [ "$manifest_lane" != "$OPT_LANE" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 262)"
    fi
    if [ "${#manifest_platform_key}" -ne 16 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 266)"
    fi
    case "$manifest_platform_key" in
        *[!0123456789ABCDEF]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 266)" ;;
    esac
    if [ "$manifest_platform_key" != "$PLATFORM_KEY_ID" ]; then
        report_exit "refusal" "pin-mismatch" "$(solstone_msg 265)"
    fi
    case "$manifest_min_revision" in
        ""|0|0*|*[!0123456789]*)
            report_exit "refusal" "schema-invalid" "$(solstone_msg 264)"
            ;;
    esac
    if [ "${#manifest_min_revision}" -gt 20 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 264)"
    fi
    if revision_is_older "$INSTALLER_REVISION" "$manifest_min_revision"; then
        report_exit "refusal" "revision-too-old" "$(solstone_msg 271 "$manifest_min_revision" "$INSTALLER_REVISION")"
    fi
}

enforce_file_limit() {
    limited_file="$1"
    byte_limit="$2"
    response_label="$3"
    file_bytes=$(wc -c < "$limited_file" 2>/dev/null) || file_bytes=0
    if [ "$file_bytes" -gt "$byte_limit" ]; then
        rm -f "$limited_file"
        report_exit "refusal" "response-too-large" "$(solstone_msg 335 "$response_label" "$byte_limit")"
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
    ') || report_exit "refusal" "latest-invalid" "$(solstone_msg 251)"
    RESOLVED_VERSION=$(dd if="$latest_path" bs=1 count="$latest_shape" 2>/dev/null)
    if ! is_catalogue_coordinate "$RESOLVED_VERSION"; then
        report_exit "refusal" "latest-invalid" "$(solstone_msg 250)"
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
        http_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 2 --retry-delay 1 --max-redirs 0 -w "%{http_code}" -D "$hdr_file" -o "$dest_path" "$src_url") || http_code="000"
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
                report_exit "refusal" "redirect-refused" "$(solstone_msg 331 "$src_url")"
            fi
            validate_url_security "$loc"
            case "$loc" in
                *\?*)
                    report_exit "refusal" "redirect-refused" "$(solstone_msg 332)"
                    ;;
            esac
            loc_authority=$(printf '%s\n' "$loc" | sed -E 's|^([^:]+://[^/]+).*$|\1|')
            if [ "$loc_authority" != "$init_authority" ]; then
                report_exit "refusal" "redirect-refused" "$(solstone_msg 332)"
            fi

            hop2_code=$(curl -q -s -S --connect-timeout 10 --speed-limit 1 --speed-time 120 --retry 2 --retry-delay 1 --max-redirs 0 -w "%{http_code}" -D "$hdr_file" -o "$dest_path" "$loc") || hop2_code="000"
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
                report_exit "refusal" "redirect-refused" "$(solstone_msg 274 "$hop2_code" "$loc")"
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
        report_exit "refusal" "digest-mismatch" "$(solstone_msg 354 "SHA256" "$file_path" "$expected_hex" "$actual_hex")"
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
    [ -x "$MINISIGN" ] || report_exit refusal verifier-missing "$(solstone_msg 272 "minisign")"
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
            report_exit "refusal" "missing-value" "$(solstone_msg 278 "$2" "--help")"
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
        report_exit "refusal" "response-too-large" "$(solstone_msg 335 "$psif_label" "$psif_max")"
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
            report_exit "refusal" "missing-value" "$(solstone_msg 278 "--pq-verifier" "--help")"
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
            report_exit "refusal" "origin-invalid" "$(solstone_msg 327 "https://updates.solstone.app")"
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
            report_exit refusal lane-mismatch "$(solstone_msg 386 "$ipm_bound_tree_prefix" "$ipm_bound_tree_lane" "--lane" "$ipm_bound_tree_lane")"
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
        report_exit "refusal" "origin-invalid" "$(solstone_msg 327 "https://updates.solstone.app")"
    fi
    if [ -n "$ipm_locked_pkg_verifier" ]; then
        PQ_VERIFIER="$ipm_locked_pkg_verifier"
    else
        PQ_VERIFIER=$(pq_find_installed_verifier "$ipm_recorded_jprefix" "$ipm_standalone_jprefix") \
            || report_exit "refusal" "verifier-missing" "$(solstone_msg 186 "solstone")"
        if [ -n "$ipm_recorded_jprefix" ] && [ -n "$ipm_recorded_jlane" ] && [ "$ipm_recorded_jlane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 386 "$ipm_recorded_jprefix" "$ipm_recorded_jlane" "--lane" "$ipm_recorded_jlane")"
        elif [ -z "$ipm_recorded_jprefix" ] && [ -n "$ipm_standalone_jprefix" ] && [ -n "$ipm_standalone_lane" ] && [ "$ipm_standalone_lane" != "$OPT_LANE" ]; then
            report_exit refusal lane-mismatch "$(solstone_msg 386 "$ipm_standalone_jprefix" "$ipm_standalone_lane" "--lane" "$ipm_standalone_lane")"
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
            report_exit "refusal" "origin-invalid" "$(solstone_msg 327 "https://updates.solstone.app")"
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
        *) report_exit "refusal" "unsupported-arch" "$(solstone_msg 471 "$HOST_ARCH")" ;;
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
        *) report_exit "refusal" "unsupported-arch" "$(solstone_msg 472 "$HOST_ARCH")" ;;
    esac
    t_target_name="solstone-tmux-${t_version}-${t_rust_target}.target.json"
    t_origin="${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}"
    t_sums_file="${SCRATCH_DIR}/SHA256SUMS"
    t_signature_file="${SCRATCH_DIR}/SHA256SUMS.minisig"
    t_target_file="${SCRATCH_DIR}/${t_target_name}"

    fetch_file_with_redirect_check "${t_origin}/SHA256SUMS" "$t_sums_file" 65536 "$(solstone_msg 426)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/SHA256SUMS" "$t_sums_file"
    fetch_file_with_redirect_check "${t_origin}/SHA256SUMS.minisig" "$t_signature_file" 16384 "$(solstone_msg 429)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/SHA256SUMS.minisig" "$t_signature_file"
    fetch_file_with_redirect_check "${t_origin}/${t_target_name}" "$t_target_file" 65536 "$(solstone_msg 439)"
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
        report_exit "refusal" "schema-invalid" "$(solstone_msg 427 "$t_err")"
    fi

    t_target_sum=$(awk -v wanted="$t_target_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$t_sums_file")
    if [ -z "$t_target_sum" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 428 "$t_target_name")"
    fi
    if [ "$t_target_sum" != "$t_target_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 441)"
    fi

    t_parse_err="${SCRATCH_DIR}/tmux-target.err"
    if ! awk -v schema_mode=tmux -v out_dir="$t_target_root" -f "${SCRATCH_DIR}/parse_manifest.awk" "$t_target_file" 2>"$t_parse_err"; then
        t_err=$(head -n 1 "$t_parse_err" | tr -d '\r\n')
        report_exit "refusal" "schema-invalid" "$(solstone_msg 442 "$t_err")"
    fi
    for t_required in schema_version product_version source_commit rust_target executable/name executable/sha256 artifacts/_is_list; do
        if [ ! -f "${t_target_root}/${t_required}" ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 443 "$t_required")"
        fi
    done

    t_schema=$(read_plain_value "${t_target_root}/schema_version")
    t_schema=${t_schema%x}
    if [ "$t_schema" != "1" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 445 "schema_version")"
    fi
    t_native_version=$(read_plain_value "${t_target_root}/product_version")
    t_native_version=${t_native_version%x}
    t_native_target=$(read_plain_value "${t_target_root}/rust_target")
    t_native_target=${t_native_target%x}
    if [ "$t_native_version" != "$t_version" ] || [ "$t_native_target" != "$t_rust_target" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 432)"
    fi

    t_source_commit=$(read_plain_value "${t_target_root}/source_commit")
    t_source_commit=${t_source_commit%x}
    case "$t_source_commit" in
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 437)" ;;
    esac
    if [ "${#t_source_commit}" -ne 40 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 437)"
    fi

    t_selected_name=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/filename")
    t_selected_name=${t_selected_name%x}
    t_selected_sha=$(read_plain_value "${manifest_dir}/components/tmux/arches/${HOST_ARCH}/${check_var}/sha256")
    t_selected_sha=${t_selected_sha%x}
    case "$check_var" in
        tree) t_expected_name="solstone-tmux-${t_version}-${HOST_ARCH}-linux.tar.gz" ;;
        deb) t_expected_name="solstone-tmux_${t_version}_${t_deb_arch}.deb" ;;
        rpm) t_expected_name="solstone-tmux-${t_version}-1.${t_rpm_arch}.rpm" ;;
        *) report_exit "refusal" "schema-invalid" "$(solstone_msg 435)" ;;
    esac
    if [ "$t_selected_name" != "$t_expected_name" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 434)"
    fi
    t_selected_sum=$(awk -v wanted="$t_selected_name" 'substr($0, 67) == wanted { print substr($0, 1, 64) }' "$t_sums_file")
    if [ -z "$t_selected_sum" ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 428 "$t_selected_name")"
    fi
    if [ "$t_selected_sum" != "$t_selected_sha" ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 433)"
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
        *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 430)" ;;
    esac
    if [ "${#t_exec_sha}" -ne 64 ]; then
        report_exit "refusal" "schema-invalid" "$(solstone_msg 430)"
    fi
    if [ "$t_exec_name" != "solstone-tmux" ] || [ "$t_exec_name" != "$t_platform_exec_name" ] \
        || { [ "$check_var" = tree ] && [ "$t_exec_sha" != "$t_platform_exec_sha" ]; }; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 431)"
    fi

    t_artifact_count=$(read_plain_value "${t_target_root}/artifacts/_is_list")
    t_artifact_count=${t_artifact_count%x}
    case "$t_artifact_count" in
        ""|*[!0123456789]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 425)" ;;
    esac
    t_index=0
    t_selected_matches=0
    while [ "$t_index" -lt "$t_artifact_count" ]; do
        t_item_root="${t_target_root}/artifacts/${t_index}"
        for t_field in name sha256; do
            if [ ! -f "${t_item_root}/${t_field}" ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 424 "$t_field")"
            fi
        done
        t_item_name=$(read_plain_value "${t_item_root}/name")
        t_item_name=${t_item_name%x}
        t_item_sha=$(read_plain_value "${t_item_root}/sha256")
        t_item_sha=${t_item_sha%x}
        case "$t_item_sha" in
            *[!0123456789abcdef]*) report_exit "refusal" "schema-invalid" "$(solstone_msg 423)" ;;
        esac
        if [ "${#t_item_sha}" -ne 64 ]; then
            report_exit "refusal" "schema-invalid" "$(solstone_msg 423)"
        fi
        if [ "$t_item_name" = "$t_selected_name" ]; then
            if [ "$t_selected_matches" -ne 0 ]; then
                report_exit "refusal" "schema-invalid" "$(solstone_msg 440)"
            fi
            t_selected_matches=$((t_selected_matches + 1))
            if [ "$t_item_sha" != "$t_selected_sha" ]; then
                report_exit "refusal" "release-coherence" "$(solstone_msg 438)"
            fi
        fi
        t_index=$((t_index + 1))
    done
    if [ "$t_selected_matches" -eq 0 ]; then
        report_exit "refusal" "release-coherence" "$(solstone_msg 444)"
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

        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 355 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 1 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 5 > /dev/tty)
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 8 > /dev/tty)
        ism_tries=0
        while :; do
            (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 346 "Enter" > /dev/tty)
            read -r choice < /dev/tty \
                || report_exit "refusal" "invalid-selection" "$(solstone_msg 284 "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop")"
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

    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 355 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 2 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 5 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 6 > /dev/tty)
    (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 9 > /dev/tty)
    ism_tries=0
    while :; do
        (SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 347 "Enter" > /dev/tty)
        read -r choice < /dev/tty \
            || report_exit "refusal" "invalid-selection" "$(solstone_msg 284 "curl -fsSL https://solstone.app/install.sh | sh -s -- --components journal" "all, journal, desktop, tmux")"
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
    verify_pkg_helper_integrity || report_exit "refusal" "helper-missing" "$(solstone_msg 304 "$helper_bin")"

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
        command -v sudo >/dev/null 2>&1 || report_exit refusal privilege-required "$(solstone_msg 307 "sudo")"
        if [ "$OPT_NON_INTERACTIVE" -eq 0 ] && [ "$OPT_JSON" -eq 0 ] && [ -t 0 ]; then
            sudo -v || report_exit refusal privilege-required "$(solstone_msg 368 "sudo")"
        fi
        sudo_prefix="sudo -n "
    fi
    if ! ping_res=$(printf "PING\n" | run_pkg_helper 2>/dev/null); then
        package_protocol_failure "$ping_res" "privilege-required" "$(solstone_msg 306 "sudo" "sudo -v")"
    fi
    [ "$ping_res" = "PONG" ] || package_protocol_failure "$ping_res" "privilege-required" "$(solstone_msg 303)"
    if ! sweep_res=$(printf "SWEEP_PKG_STAGE %s\n" "$$" | run_pkg_helper 2>/dev/null); then
        case "$sweep_res" in
            ERROR:*)
                package_protocol_failure "$sweep_res" "package-install-failed" "$(solstone_msg 303)"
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
            [ $# -eq 1 ] || report_exit "refusal" "query-malformed" "$(solstone_msg 311)"
            ;;
        INSTALLED|CONFIG_FILES|UNCONFIGURED)
            if [ $# -ne 4 ] || [ "$PQUERY_NAME" != "$pqc_name" ]; then
                report_exit "refusal" "query-malformed" "$(solstone_msg 312)"
            fi
            ;;
        *) report_exit "refusal" "query-malformed" "$(solstone_msg 313)" ;;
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
            report_exit "refusal" "digest-mismatch" "$(solstone_msg 298)"
            ;;
    esac
    plan_req="PLAN_PKG $PKG_VARIANT $pfi_path $PC_SHA $PC_BYTES $$"
    [ -z "${PKG_EXTRA_OPT:-}" ] || plan_req="$plan_req $PKG_EXTRA_OPT"
    if ! PPLAN_OUT=$(printf "%s\n" "$plan_req" | run_pkg_helper); then
        package_protocol_failure "$PPLAN_OUT" "package-install-failed" "$(solstone_msg 302 "$PC_FILENAME")"
    fi
    case "$PPLAN_OUT" in
        ERROR:*)
            package_protocol_failure "$PPLAN_OUT" "package-install-failed" "$(solstone_msg 302 "$PC_FILENAME")"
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
            [ "${5:-}" = "DEBIAN_FRONTEND=noninteractive" ] || plan_valid=0
            [ "${6:-}" = "apt-get" ] || plan_valid=0
            [ "${7:-}" = "install" ] || plan_valid=0
            [ "${8:-}" = "-y" ] || plan_valid=0
            [ "${9:-}" = "--reinstall" ] || plan_valid=0
            [ "${10:-}" = "--no-remove" ] || plan_valid=0
            if [ "${PKG_EXTRA_OPT:-}" = "no-weak-deps" ]; then
                [ "$#" -eq 12 ] || plan_valid=0
                [ "${11:-}" = "--no-install-recommends" ] || plan_valid=0
                [ "${12:-}" = "$plan_staged" ] || plan_valid=0
            else
                [ "$#" -eq 11 ] || plan_valid=0
                [ "${11:-}" = "$plan_staged" ] || plan_valid=0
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
        report_exit "refusal" "plan-invalid" "$(solstone_msg 298)"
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
            package_command_declined consent-required "$(solstone_msg 297)"
        elif ! { sh -c 'test -t 0' </dev/tty; } >/dev/null 2>&1; then
            package_command_declined consent-required "$(solstone_msg 297)"
        else
            if [ "$consent_to_tty" -eq 1 ]; then
                printf '%s\n' "$(SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 341 "yes" "no")" > /dev/tty
            else
                printf '%s\n' "$(solstone_msg 341 "yes" "no")" >&2
            fi
            if read -r consent_reply < /dev/tty; then
                package_reply_is_yes "$consent_reply" \
                    || package_command_declined consent-declined "$(solstone_msg 299)"
            else
                package_command_declined consent-required "$(solstone_msg 297)"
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
            MOVE_ROOT_MESSAGE="$(solstone_msg 359)"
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
    [ -x "$pas_binary" ] || report_exit refusal setup-failed "$(solstone_msg 309 "$pas_binary")"
    "$pas_binary" "$pas_action" >&2 || report_exit refusal setup-failed "$(solstone_msg 351 "$pas_role")"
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
    [ -x "$JOURNAL_LAUNCHER" ] || report_exit "refusal" "setup-failed" "$(solstone_msg 308)"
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
        report_exit "refusal" "setup-failed" "$(journal_models_unfinished_message "$JOURNAL_COMMAND" "$(solstone_msg 340 "install.sh")")"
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
    printf '%s' "$(solstone_msg 391 "$1" "install-models --variant auto" "$2")"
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
            || report_exit "refusal" "ownership-unknown" "$(solstone_msg 455 "$rpsp_component")"
        case "$rpsp_policy" in 0|1) ;; *) report_exit "refusal" "ownership-unknown" "$(solstone_msg 453 "$rpsp_component")" ;; esac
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
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 457)"
    fi
    if ! tca_role=$(receipt_value "$tca_receipt" "component:${tca_component}" role 2>/dev/null); then
        return 0
    fi
    TREE_CLAIM=1
    tca_route=$(receipt_value "$tca_receipt" "component:${tca_component}" route 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
    tca_prefix=$(receipt_value "$tca_receipt" "component:${tca_component}" prefix 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
    tca_arch=$(receipt_value "$tca_receipt" "component:${tca_component}" arch 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
    tca_version=$(receipt_value "$tca_receipt" "component:${tca_component}" version 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
    tca_status=$(receipt_value "$tca_receipt" "component:${tca_component}" status 2>/dev/null) \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
    tca_versions="$tca_version"
    case "$tca_status:$tca_component" in
        installed:*) ;;
        pending:journal|pending:cli)
            tca_prior=$(receipt_value "$tca_receipt" "component:${tca_component}" prior_version 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            [ -z "$tca_prior" ] || tca_versions="$tca_versions $tca_prior"
            ;;
        *) tca_status=invalid ;;
    esac
    tca_owned_prefix="$OPT_PREFIX"
    case "$tca_component" in journal|cli) tca_owned_prefix="${JOURNAL_PREFIX:-$OPT_PREFIX}" ;; esac
    if [ "$tca_role" != "$tca_component" ] || [ "$tca_route" != "tree" ] \
        || [ "$tca_prefix" != "$tca_owned_prefix" ] || [ "$tca_arch" != "$HOST_ARCH" ] \
        || [ "$tca_status" = invalid ] || [ -z "$tca_version" ]; then
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 452 "$tca_component")"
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
                    report_exit refusal signature-invalid "$(solstone_msg 480)"
                fi
            fi
            ;;
        desktop|tmux)
            tca_current=$(receipt_value "$tca_receipt" "component:${tca_component}" current 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            tca_target=$(receipt_value "$tca_receipt" "component:${tca_component}" current_target 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            tca_public=$(receipt_value "$tca_receipt" "component:${tca_component}" public_path 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            tca_rel=$(receipt_value "$tca_receipt" "component:${tca_component}" executable_relpath 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            tca_sha=$(receipt_value "$tca_receipt" "component:${tca_component}" executable_sha256 2>/dev/null) \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 454 "$tca_component")"
            if [ "${catalogue_has_tmux:-1}" -eq 0 ] && [ "$tca_component" = "tmux" ]; then
                tca_name=$(basename "$tca_public")
            else
                tca_name=$(cat "${manifest_dir}/components/${tca_component}/arches/${HOST_ARCH}/tree/executable/name")
            fi
            tca_root="${OPT_PREFIX}/opt/solstone/${tca_component}"
            case "$tca_target" in ''|*/*|.|..) report_exit "refusal" "ownership-unknown" "$(solstone_msg 451 "$tca_component")" ;; esac
            app_tree_relpath_valid "$tca_component" "$tca_version" "$tca_arch" "$tca_name" "$tca_rel" \
                || report_exit "refusal" "ownership-unknown" "$(solstone_msg 450 "$tca_component")"
            if [ "$tca_current" != "${tca_root}/current" ] || [ "$tca_public" != "${OPT_PREFIX}/bin/${tca_name}" ]; then
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 456 "$tca_component")"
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
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 322 "$tca_component")"
                fi
            fi
            if [ -e "$tca_public" ] || [ -L "$tca_public" ]; then
                if [ ! -L "$tca_public" ] || [ "$(readlink "$tca_public")" != "${tca_current}/${tca_rel}" ]; then
                    report_exit "refusal" "ownership-unknown" "$(solstone_msg 329 "$tca_component")"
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
        report_exit "refusal" "ownership-unknown" "$(solstone_msg 461 "$tca_component")"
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
    report_exit refusal standalone-unverified "$(solstone_msg 385 "$STANDALONE_PREFIX" "$1" "https://github.com/solpbc/solstone/blob/main/INSTALL.md")"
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
        report_exit refusal lane-mismatch "$(solstone_msg 386 "$dsj_prefix" "$dsj_lane" "--lane" "$dsj_lane")"
    fi
    if [ -n "$dsj_wanted" ] && [ "$dsj_wanted" != "$dsj_role" ]; then
        report_exit refusal role-conflict "$(solstone_msg 387 "$dsj_prefix" "$dsj_role" "--components" "$dsj_role")"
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
        standalone_refuse "$(solstone_msg 411)"
    fi
    for dsj_file in .release .archive-sha256; do
        if [ -L "${dsj_dest}/${dsj_file}" ] || [ ! -f "${dsj_dest}/${dsj_file}" ]; then
            standalone_refuse "$(solstone_msg 410 "$dsj_file")"
        fi
    done
    dsj_digest=$(cat "${dsj_dest}/.archive-sha256")
    case "$dsj_digest" in *[!0123456789abcdef]*|'') standalone_refuse "$(solstone_msg 409)" ;; esac
    [ "${#dsj_digest}" -eq 64 ] || standalone_refuse "$(solstone_msg 409)"
    [ "$dsj_entry" = "${dsj_version}-$(printf '%s' "$dsj_digest" | cut -c1-12)" ] \
        || standalone_refuse "$(solstone_msg 407)"
    [ "$(plain_receipt_value "${dsj_dest}/.release" version 2>/dev/null || true)" = "$dsj_version" ] \
        || standalone_refuse "$(solstone_msg 408)"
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
            report_exit "refusal" "query-malformed" "$(solstone_msg 305 "$ppi_name")"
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
                report_exit "refusal" "query-malformed" "$(solstone_msg 305 "$ppi_name")"
            fi
            case "$1" in
                ii) PPROBE_STATE=INSTALLED ;;
                iU|iF|iW|it) PPROBE_STATE=UNCONFIGURED ;;
                rc) return 0 ;;
                *) report_exit refusal query-malformed "$(solstone_msg 321 "$ppi_name" "dpkg --audit")" ;;
            esac
            PPROBE_VERSION="$2"
            PPROBE_ARCH="$3"
        else
            ppi_status=$?
            [ "$ppi_status" -eq 1 ] || report_exit "refusal" "query-failed" "$(solstone_msg 76 "$ppi_name")"
        fi
        return 0
    fi
    command -v rpm >/dev/null 2>&1 || report_exit "refusal" "query-unavailable" "$(solstone_msg 336 "rpm")"
    if ppi_out=$(rpm -q --qf '%{VERSION}-%{RELEASE} %{ARCH}\n' "$ppi_name" 2>/dev/null); then
        set -- $ppi_out
        [ "$#" -eq 2 ] || report_exit "refusal" "query-malformed" "$(solstone_msg 305 "$ppi_name")"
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
    report_exit refusal "$1" "$(solstone_msg 416 "$2")"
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
            adopt_refuse package-unconfigured "$(solstone_msg 402 "$aip_name" "$aip_audit")"
            ;;
    esac
    [ "$PPROBE_ARCH" = "$aip_arch" ] \
        || adopt_refuse ownership-unknown "$(solstone_msg 400 "$aip_name" "$PPROBE_ARCH" "$aip_arch")"
    if [ "$PPROBE_VERSION" != "$aip_version" ]; then
        if package_candidate_is_older "$PPROBE_VERSION" "$aip_version"; then
            adopt_refuse downgrade-route-unsupported "$(solstone_msg 401 "$aip_name" "$PPROBE_VERSION")"
        fi
        ADOPT_PACKAGE_REPLACE="${ADOPT_PACKAGE_REPLACE}${ADOPT_PACKAGE_REPLACE:+ }${aip_component}"
        return 0
    fi
    aip_root=""
    if [ "$TEST_SEAM" -eq 1 ] && [ -n "${SOLSTONE_FAKE_ROOT:-}" ]; then aip_root="$SOLSTONE_FAKE_ROOT"; fi
    aip_count=$(cat "${aip_base}/archive_inventory/_is_list" 2>/dev/null || true)
    case "$aip_count" in ''|*[!0123456789]*|0) adopt_refuse ownership-unknown "$(solstone_msg 421 "$aip_name")" ;; esac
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
        adopt_refuse ownership-unknown "$(solstone_msg 422 "$aip_name")"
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
            *) adopt_refuse ownership-unknown "$(solstone_msg 398 "$aip_name" "$aip_path")" ;;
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
        adopt_refuse digest-mismatch "$(solstone_msg 380 "$aip_name")"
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
        adopt_refuse digest-mismatch "$(solstone_msg 399 "" "$aip_name")"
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
        report_exit "refusal" "receipt-read-failed" "$(solstone_msg 317)"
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
    [ "$PLS_ROUTE" = "$PKG_VARIANT" ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 314 "$pca_component")"
    package_probe_identity "$PLS_NAME"
    if [ "$PPROBE_STATE" = "ABSENT" ]; then
        if [ "$pca_mode" != "removal" ] && [ "$PLS_PHASE" != "intended" ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 316 "$pca_component")"
        fi
        PACKAGE_STATE_PRESENT=0
        return 0
    fi
    PACKAGE_STATE_PRESENT=1
    if [ "$PPROBE_STATE" = UNCONFIGURED ] && [ "$PLS_PHASE" != intended ]; then
        report_exit refusal ownership-unknown "$(solstone_msg 463 "$PLS_NAME" "dpkg --audit")"
    fi
    pca_match=0
    if [ "$PPROBE_VERSION" = "$PLS_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_ARCH" ]; then pca_match=1; fi
    if [ "$PLS_HAS_PRIOR" -eq 1 ] && [ "$PPROBE_VERSION" = "$PLS_PRIOR_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_PRIOR_ARCH" ]; then pca_match=1; fi
    if [ "${PLS_HAS_ADOPT_PRIOR:-0}" -eq 1 ] && [ "$PPROBE_VERSION" = "$PLS_ADOPT_PRIOR_VERSION" ] && [ "$PPROBE_ARCH" = "$PLS_ADOPT_PRIOR_ARCH" ]; then pca_match=1; fi
    [ "$pca_match" -eq 1 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 301 "$pca_component")"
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
                rcr_unrecorded="$(solstone_msg 484)"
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
        report_exit "refusal" "no-selection" "$(solstone_msg 285)"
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
                report_exit refusal missing-value "$(solstone_msg 278 "${1%=}" "--help")"
                ;;
            --components|--no-start-components|--lane|--version|--route|--prefix|--origin|--pq-verifier|--pq-trust|--pq-offer|--pq-state-dir)
                if [ "$#" -lt 2 ] || [ -z "$2" ]; then
                    report_exit refusal missing-value "$(solstone_msg 278 "$1" "--help")"
                fi
                case "$2" in -*) report_exit refusal missing-value "$(solstone_msg 278 "$1" "--help")" ;; esac
                ;;
        esac
        case "$1" in
            --components)
                OPT_COMPONENTS="$2"
                shift 2
                ;;
            --components=*)
                OPT_COMPONENTS="${1#*=}"
                [ -n "$OPT_COMPONENTS" ] || report_exit refusal missing-value "$(solstone_msg 277 "--components")"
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
                _sol_unknown=$(solstone_msg 467 "$1"; printf '%s' x)
                report_exit "refusal" "unknown-argument" "${_sol_unknown%x}"
                ;;
        esac
    done
    if [ -n "$OPT_PQ_VERIFIER" ] || [ -n "$OPT_PQ_TRUST" ] || [ -n "$OPT_PQ_OFFER" ] || [ -n "$OPT_PQ_STATE_DIR" ]; then
        if [ -z "$OPT_PQ_VERIFIER" ] || [ -z "$OPT_PQ_TRUST" ] || [ -z "$OPT_PQ_OFFER" ]; then
            report_exit refusal missing-value "$(solstone_msg 278 "--pq-verifier" "--help")"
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
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 459 "$pv_comp")"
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
                report_exit "refusal" "unknown-component" "$(solstone_msg 469 "$ansc_c")"
                ;;
        esac
    done
    [ "$ansc_added" -eq 1 ] || report_exit refusal missing-value "$(solstone_msg 277 "--no-start-components")"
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
        rud_how="$(solstone_msg 489)"
    fi
    rm -rf -- "$rud_dest"
    report_exit "refusal" "runtime-libraries-missing" "$(solstone_msg 404 "${rud_missing:+: $rud_missing}" "$rud_how")"
}

journal_viewer_install_hint() {
    jvi_exec=$1
    [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || return 0
    [ -x "$jvi_exec" ] || return 0
    jvi_status=0
    "$jvi_exec" --check >/dev/null 2>&1 || jvi_status=$?
    case "$jvi_status" in
        0) return 0 ;;
        3) printf '%s\n' "$(solstone_msg 249)" >&2; return 0 ;;
    esac
    if command -v apt-get >/dev/null 2>&1; then
        jvi_command="sudo apt install bubblewrap xdg-dbus-proxy libgtk-4-1 libsoup-3.0-0 libenchant-2-2 libhyphen0 libsecret-1-0 libharfbuzz-icu0 libwebpmux3 libwebpdemux2 libxslt1.1 libevdev2 libgudev-1.0-0 libgles2 libegl1 libatomic1 libwayland-server0 gstreamer1.0-gl gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav"
    elif command -v zypper >/dev/null 2>&1; then
        jvi_command="sudo zypper install bubblewrap xdg-dbus-proxy gstreamer-plugins-good gstreamer-plugins-bad 'libgtk-4.so.1()(64bit)' 'libsoup-3.0.so.0()(64bit)' 'libharfbuzz-icu.so.0()(64bit)' 'libwebpdemux.so.2()(64bit)' 'libwebpmux.so.3()(64bit)' 'libenchant-2.so.2()(64bit)' 'libhyphen.so.0()(64bit)' 'libsecret-1.so.0()(64bit)' 'libxslt.so.1()(64bit)' 'libEGL.so.1()(64bit)' 'libGLESv2.so.2()(64bit)' 'libevdev.so.2()(64bit)' 'libgudev-1.0.so.0()(64bit)' 'libgstgl-1.0.so.0()(64bit)' 'libwayland-server.so.0()(64bit)' 'libatomic.so.1()(64bit)'"
    elif command -v dnf >/dev/null 2>&1; then
        jvi_command="sudo dnf install bubblewrap xdg-dbus-proxy gstreamer1-plugins-good gstreamer1-plugins-bad-free 'libgtk-4.so.1()(64bit)' 'libsoup-3.0.so.0()(64bit)' 'libharfbuzz-icu.so.0()(64bit)' 'libwebpdemux.so.2()(64bit)' 'libwebpmux.so.3()(64bit)' 'libenchant-2.so.2()(64bit)' 'libhyphen.so.0()(64bit)' 'libsecret-1.so.0()(64bit)' 'libxslt.so.1()(64bit)' 'libEGL.so.1()(64bit)' 'libGLESv2.so.2()(64bit)' 'libevdev.so.2()(64bit)' 'libgudev-1.0.so.0()(64bit)' 'libgstgl-1.0.so.0()(64bit)' 'libwayland-server.so.0()(64bit)' 'libatomic.so.1()(64bit)'"
        if [ -f /etc/fedora-release ]; then
            jvi_command="$jvi_command gstreamer1-plugin-openh264"
        fi
    elif command -v pacman >/dev/null 2>&1; then
        jvi_command="sudo pacman -S --needed gtk4 libsoup3 libwebp libxslt harfbuzz-icu enchant hyphen libsecret libglvnd mesa bubblewrap xdg-dbus-proxy libgudev libevdev gst-plugins-base gst-plugins-good gst-plugins-bad gst-libav"
    else
        return 0
    fi
    printf '%s\n' "$(solstone_msg 248 "$jvi_command")" >&2
}

run_tree_component() {
    manifest_dir="${SCRATCH_DIR}/manifest"
    for rti_component in $SELECTED_COMPONENTS; do
        tree_component_authority "$rti_component" complete
        if [ "$TREE_CLAIM" -eq 0 ] && [ "$TREE_STATE_PRESENT" -eq 1 ]; then
            report_exit "refusal" "ownership-unknown" "$(solstone_msg 459 "$rti_component")"
        fi
    done
    receipt_file=$(tree_receipt_path)
    receipt_dir=$(dirname "$receipt_file")
    mkdir -p "$receipt_dir" || report_exit "refusal" "receipt-write-failed" "$(solstone_msg 48 "$receipt_dir")"
    if [ -L "$receipt_file" ] || { [ -e "$receipt_file" ] && [ ! -f "$receipt_file" ]; }; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 458 "$receipt_file")"
    fi
    receipt_probe="${receipt_dir}/.install.conf.probe.$$"
    if ! (umask 077 && : > "$receipt_probe") || ! rm -f "$receipt_probe"; then
        report_exit "refusal" "receipt-write-failed" "$(solstone_msg 449 "$receipt_dir")"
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
                    report_exit refusal signature-invalid "$(solstone_msg 420 "https://updates.solstone.app/solstone-journal/install.sh")"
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
                report_exit "refusal" "setup-failed" "$(journal_models_unfinished_message "$(installed_journal_command "$b_component_version" "${JOURNAL_PREFIX:-$OPT_PREFIX}/current/bin")" "$(solstone_msg 340 "install.sh")")"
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
                report_exit refusal signature-invalid "$(solstone_msg 390)"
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
                journal_viewer_install_hint "${exec_path%/*}/solstone-linux-journal"
            fi

            exec_relpath=${exec_path#"${comp_dest}/"}
            if [ -e "$comp_current" ] && [ ! -L "$comp_current" ]; then
                report_exit "refusal" "ownership-conflict" "$(solstone_msg 119 "$comp")"
            fi
            if [ -e "$symlink_target" ] && [ ! -L "$symlink_target" ]; then
                report_exit "refusal" "ownership-conflict" "$(solstone_msg 328 "$symlink_target")"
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
        add_notice "$(solstone_msg 486 "${JOURNAL_PREFIX:-$OPT_PREFIX}")"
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
                report_exit "refusal" "ownership-unknown" "$(solstone_msg 300 "$PC_NAME")"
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
                report_exit refusal ownership-unknown "$(solstone_msg 462 "$PC_NAME")"
            fi
            PC_PUBLISH_INTENDED=0
            package_fetch_install
            package_publish_phase "$PC_ROLE" payload payload
            package_complete_after_payload
            continue
        fi
        [ "$PQUERY_STATE" = "INSTALLED" ] || report_exit "refusal" "query-malformed" "$(solstone_msg 310)"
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
            add_notice "$(solstone_msg 403 "$PC_NAME")"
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
            report_exit "refusal" "receipt-write-failed" "$(solstone_msg 370)"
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
        [ "$TREE_STATE_PRESENT" -eq 0 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 460 "$utc_component")"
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
                || report_exit "refusal" "handler-missing" "$(solstone_msg 348 "$utc_component")"
            utc_handler="${utc_handlers}/${utc_component}/v1/uninstall-${utc_component}-service"
            if [ -f "$utc_handler" ]; then
                chmod 0755 "$utc_handler" || report_exit "refusal" "handler-failed" "$(solstone_msg 59 "$utc_component")"
                "$utc_handler" --prefix "$OPT_PREFIX" --binary "$utc_binary" --route tree --role "$utc_component" >&2 \
                    || report_exit "refusal" "handler-failed" "$(solstone_msg 465 "$utc_component")"
            elif [ "$utc_component" = "tmux" ]; then
                "$utc_binary" uninstall-service >&2 \
                    || report_exit "refusal" "handler-failed" "$(solstone_msg 352 "$utc_component")"
            else
                report_exit "refusal" "handler-missing" "$(solstone_msg 466 "$utc_component")"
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
        [ "$PACKAGE_STATE_PRESENT" -eq 0 ] || report_exit "refusal" "ownership-unknown" "$(solstone_msg 320 "$upc_component")"
        UNCHANGED_COMPONENTS="${UNCHANGED_COMPONENTS}${UNCHANGED_COMPONENTS:+ }${upc_component}"
        return 0
    fi
    package_load_section "$PACKAGE_RECEIPT_FILE" "$upc_component" \
        || report_exit "refusal" "ownership-unknown" "$(solstone_msg 315 "$upc_component")"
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
        { [ "$PQUERY_STATE" = "ABSENT" ] || [ "$PQUERY_STATE" = "CONFIG_FILES" ]; } || report_exit "refusal" "package-remove-failed" "$(solstone_msg 318 "$upc_name")"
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
        MOVE_ROOT_MESSAGE="$(solstone_msg 362)"
        move_say "$(solstone_msg 362)"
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
        MOVE_ROOT_MESSAGE="$(solstone_msg 363)"
        move_say "$(solstone_msg 363)"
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
                printf '\n%s\n' "$(solstone_msg 418)"
            else
                printf '\n%s\n' "$(solstone_msg 419)"
            fi
            if ! desktop_config_exists; then
                printf '%s\n' "$(solstone_msg 290)"
            fi
            printf '%s' "$(solstone_msg 273 "yes" "no")"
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
        MOVE_ROOT_MESSAGE="$(solstone_msg 359)"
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
                printf '%s\n' "$(SOLSTONE_LANG=$SOLSTONE_HUMAN_LANG solstone_msg 341 "yes" "no")" > /dev/tty
            else
                printf '%s\n' "$(solstone_msg 341 "yes" "no")" >&2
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
        report_exit "refusal" "pin-mismatch" "$(solstone_msg 275 "verifier_id" "$rtm_verifier" "minisign" "${DESKTOP_KEY_ID}")"
    fi
    [ "$DESKTOP_PREFLIGHT_DONE" -eq 1 ] || preflight_desktop_authority
    if [ "$check_var" != "tree" ] && [ "$TEST_SEAM" -eq 0 ]; then
        for package_tool in $(package_route_tools); do
            command -v "$package_tool" >/dev/null 2>&1 || report_exit refusal missing-package-tool "$(solstone_msg 319 "$package_tool")"
        done
    fi

    if ! create_tmux_marker; then
        move_say "$(solstone_msg 364 "$HOME" "/.local/share/solstone-linux/desktop-capture-off")"
        MOVE_ROOT_CODE="move-not-started"
        MOVE_ROOT_MESSAGE="$(solstone_msg 361)"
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
                MOVE_ROOT_MESSAGE="$(solstone_msg 360)"
                rtm_line="curl -fsSL https://solstone.app/install.sh | sh -s -- --uninstall --components tmux --lane $(shell_quote "$OPT_LANE")"
                [ "$TMUX_OLD_ROUTE" != "tree" ] || rtm_line="${rtm_line} --prefix $(shell_quote "$TMUX_OLD_PREFIX")"
                move_say "$rtm_line"
            fi
            ;;
        75)
            TMUX_MOVE_REASON="retry"
            MOVE_ROOT_MESSAGE="$(solstone_msg 358)"
            ;;
        *)
            TMUX_MOVE_STATUS="failed"
            TMUX_MOVE_REASON="failed"
            MOVE_ROOT_MESSAGE="$(solstone_msg 357)"
            rtm_last=$(awk 'NF { line = $0 } END { print line }' "$rtm_err" 2>/dev/null || true)
            if [ -n "$rtm_last" ]; then
                move_say "$(solstone_msg 405 "$rtm_last")"
            else
                move_say "$(solstone_msg 406 "$rtm_code")"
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
    report_exit "success" "uninstalled" "$(solstone_msg 349)"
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
        de|it|te|th|hi|my|fr) printf '%s\n' "$_sol_tag"; return ;;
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
            de|fr|es|it|en|pt) _sol_max=latn ;;
            hi) _sol_max=deva ;;
            te) _sol_max=telu ;;
            th) _sol_max=thai ;;
            my) _sol_max=mymr ;;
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
installer-journal-viewer-dependencies
installer-journal-viewer-system-package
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
    _sol_pack_left=$((_sol_pack_id - 1))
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
your journal will open in your browser. to install the desktop libraries for its own window, run 1.your journal will open in your browser. to use the journal window on this computer, install the solstone desktop system package with its AppArmor profile.Latest platform version is invalidLatest version response is malformedmacos did not accept the downloaded 1macos did not accept the downloaded 1 disk imagemacos did not accept the installed 1macos version could not be determinedmacos version 1 is not supportedmanifest catalogue coordinate does not match the requested coordinatemanifest 1 exceeds maximum digitsmanifest 1 is invalidManifest contains duplicate keys (1)Manifest is missing required field 1Manifest lane does not match the requested laneManifest lane is invalidManifest minimum installer revision is invalidManifest platform key ID does not match the embedded pinManifest platform key ID is invalidmanifest platform version does not match the requested coordinatemanifest platform version is invalidmanifest protocol version must be 1Manifest rejected by RFC 8785 schema whitelist parser (1)Manifest requires minimum installer revision 1 (current installer is revision 2)1 became unavailable during verification. Run the installer again.move solstone for tmux into the solstone app? answer 1 or 2: Multi-hop redirect or non-200 code (1) from 2Native authority 1 '2' does not match expected pin '3:4' for component desktopNative authority 1 '2' does not match expected pin '3' for component 41 needs a value1 needs a value; see 21 needs an absolute directory1 2 needs 3, which was not found. Nothing was changed. To fix: leave out 4, and the installer uses its default tree route.Neithernext: open solstone from your app menu. its journal tab finds a journal on this computer, or takes a pairing link from one on another computer.No component selection was madeNo component selection was made (to skip the menu, run: 1; choices: 2)No installed components were detected for upgrade1 2 nor 31. Nothing in your journal was removed. 2 the same 3 command again, and it will finish installing the journal.Notice: 1Notice: 1 was installed, but its disk image remains mounted.on this computer the solstone app won't take in your screen, audio or desktop activity until you turn them on in the app.Once the problem above is fixed, runonce the problem above is fixed, runone of them is needed to download solstoneOperating system 1 is not supported by Solstoneor open solstone from your app menu: its journal tab finds your journal, and one press connects.Origin is not approved: 1package command needs approval before it can runpackage command plan was not usablepackage command was not approvedPackage database does not confirm payload receipt for 1Package database identity for 1 does not match its receiptPackage helper failed to plan package 1Package helper PING failedPackage helper script not found at 1Package identity for 1 is malformedpackage operations need 1 access; run 2, then retry, or use the tree routepackage operations need 1; install it or use the tree routePackage-owned journal launcher is unavailablepackage-owned launcher 1 is unavailablePackage query returned an unsupported statePackage query returned malformed absencePackage query returned malformed identityPackage query returned malformed outputPackage receipt for 1 does not match this host routePackage receipt for 1 is malformedPackage receipt for 1 is not confirmed by the package databasePackage receipt is not a readable regular filePackage 1 remains installedpackage route requires 1; install it or use the tree routePackage state for 1 has no ownership receiptpackage state for 1 needs inspection with 2Payload directory for 1 is not ownedplatform catalogueplatform signaturepreview complete; no changes made.preview complete; no changes madeProduction installer origin must be 1Public path 1 exists but is not a platform-managed symlinkPublic pointer for 1 does not match its receipt1; recovery is incomplete; preserve the payload and receipts for inspectionRedirect response missing Location header from 1Redirect scheme or authority change forbiddenreplace 1 and 2 with this computer's 3 login and address, and keep that terminal open. the second port lets an agent on this computer finish connecting from your other computer's browser.replace 1 and 2 with this computer's 3 login and address. keep that terminal open, then open 45 on the other computer. the second port lets an agent on this computer finish connecting from that browser.1 response exceeds 2 bytes1 is required to detect package ownershipRunrunrun the installer as the person who will use solstone, or pass 1 and set up services as that personrun the same 1 command again.run this package command? answer 1 or 2schema 1 manifest must not contain 1schema 2 manifest missing 1schema 2 manifest version must equal components.journal.versionSelect 1-3, or press 1 for the journal app only: Select components by number (1-3), or press 1 for the journal only: Select components by number (1-4), or press 1 for the journal only: selected binary is unavailable for 1 service removalSelected components uninstalled successfullySelected mac apps installed successfully. Open them to finish setup and receive updates.1 service operation failed; see diagnostics aboveService removal failed for 1service setup/start was skipped (1).1 mismatch for 2 (expected 3, got 4)
solstone for linux:

solstone for mac:
solstone for tmux could not be moved into the solstone app; it was left in placesolstone for tmux has not been moved yet; run the upgrade again latersolstone for tmux was kept; the move was not approvedsolstone for tmux was moved into the solstone app, but the old install could not be removedsolstone for tmux was not moved: a setting it needs could not be savedsolstone for tmux was not moved into the solstone app. to move it, run this installer as yourself, not as root.solstone for tmux was not moved into the solstone app: the move is not available on this computer yet.solstone for tmux was not moved into the solstone app: could not create 12solstone on macos requires Apple SiliconSolstone Platform Catalogue:
solstone requires macos 15 or later1 authentication failedterminal is part of the solstone app; choose desktoptest seam forced package global refresh failureThat option applies only to linux installsthe browser could not open. open the setup link above.the browser could not open. run the command above.the desktop app isn't available for 1The downloaded 1 has an invalid code signatureThe downloaded 1 has the wrong bundle identifierThe downloaded 1 has the wrong signing teamThe downloaded 1 signing identity could not be readThe downloaded 1 disk image has an invalid signatureThe files the 1 package installed are not the files of the signed release.The installed 1 has an invalid code signatureThe installed 1 has the wrong bundle identifierThe installed 1 has the wrong signing teamThe installed 1 signing identity could not be readthe journal in 1 could not be identified, so this installer did not take it over: 2. Nothing was changed. For help, see 3the journal in 1 follows the 2 lane. To keep it there, run the same command again with 3 4. Nothing was changed.the journal in 1 is installed as 2. To update it, run the same command again with 3 4. Nothing was changed.the journal in 1 was installed by the journal's own installer. To remove it with this installer, run this installer with 2 first, which takes the journal over where it is, then remove it. Nothing was changed.1; the journal installed and is ready to use, but this installer could not record that it did. Once the problem above is fixed, run the same 2 command again to record it.The Journal installer did not verify the existing files.The journal is installed, but its model installation did not finish. Nothing in your journal was removed. To finish it, run: 1 2, then 31. The journal was not installed, so 2 the same 3 command again.The mac app installer does not remove appsThe mac app installer uses the current release channelThe mac apps update themselves; open each app to update itThe mac download redirect is malformedThe mac download redirected outside its approved release channelThe package database lists something other than a file for the 1 package: 2.1the 2 package does not match the signed release.The 1 package on this computer is for 2, and this release is for 3.The 1 package on this computer, 2, is newer than this release.The 1 package on this computer is not fully installed. Check it with 2 first.the 1 package on this computer now updates with this installer.the solstone app can't start on this computer yet, because it needs libraries that aren't installed1. install them with 2 and then run the same command again.the solstone app could not take over solstone for tmux: 1the solstone app could not take over solstone for tmux (exit 1)the version it selects does not match its install receiptthe version it selects does not match its release recordthe version it selects has an invalid digest recordthe version it selects has no 1 recordthe version it selects is not a real directorythen open solstone from your app menu: its journal tab finds your journal, and one press connects.then run 1 2 on this computer to print a link. open that link on the other computer within a minute.this computer has a second journal installation in 1, from the journal's own installer, so this installer will not change either one. Nothing was changed. For help, see 21; this installer could not put back its install receipt at 21 This installer did not take it over. Nothing was changed.1. This installer did not take over your journal, and it works as it did before, in 2. 3 the same 4 command to try again.this installs the solstone app, moves solstone for tmux into it, and removes solstone for tmux. what it still has waiting goes into your journal through the solstone app, and anything that can't go stays on this computer.this moves solstone for tmux into the solstone app, and removes solstone for tmux. what it still has waiting goes into your journal through the solstone app, and anything that can't go stays on this computer. if the solstone app isn't paired yet, it pairs with the journal solstone for tmux uses.This release cannot verify the installed journal program. To verify the current installation, use the journal installer from 1 with the installed prefix, role, and journal version from its install receipt.This release has no file inventory for the 1 package.This release's file inventory for the 1 package is not usable.Tmux artifact digest is invalidTmux artifact member is missing 1Tmux artifacts array is invalidtmux checksum manifestTmux checksum manifest is invalid (1)Tmux checksum manifest is missing 1tmux checksum signatureTmux executable digest is invalidTmux executable identity does not match the selected platform entryTmux native identity does not match the selected platform entryTmux selected artifact digest does not match signed checksumsTmux selected filename does not match its producer routeTmux selected route is invalid  - tmux: Solstone Tmux Integration (role: tmux, version: 1)
Tmux source commit is invalidTmux target artifact does not match the selected platform entrytmux target manifestTmux target manifest contains duplicate selected artifactsTmux target manifest digest does not match signed checksumsTmux target manifest is invalid (1)Tmux target manifest is missing 1Tmux target manifest is missing the selected artifactTmux target 1 is unsupportedto add the solstone app on this computer, run:to finish setup, open your journal's address with 1 at the end, usually 2.to get updates through your system's updater, add the solstone repository: 1Tree receipt directory 1 is not writableTree receipt for 1 contains an unsafe executable pathTree receipt for 1 contains an unsafe targetTree receipt for 1 does not match installed statetree receipt for 1 has invalid service policyTree receipt for 1 is incompletetree receipt for 1 is missing service policyTree receipt for 1 leaves its owned pathsTree receipt path is not a readable regular fileTree receipt path 1 is not a regular fileTree state for 1 changed before installationTree state for 1 has no ownership receiptTree state for 1 is incompleteunconfigured package 1 does not match the pending installationunconfigured package 1 has no matching pending installation; inspect 2uninstall complete.Uninstall handler failed for 1Uninstall handler is missing for 1Unknown argument: 1Unknown route: 1Unrecognized component: 1Unrecognized mac component: 1Unsupported architecture for Desktop: 1Unsupported architecture for Tmux: 1unsupported 1: 2Unsupported URL scheme: 1upgrade complete.URL contains forbidden fragment: 1URL contains forbidden userinfo: 1to use the apps in this shell: 1Variant 1 for 2 on 3 is missing in manifestVerify the Journal installation before removing it.was foundwas not found1 was not moved into placewithout this installer's record, so this installer will not change it. Nothing was changed.your journal and the solstone app update themselves: once a day they check for a new version and install it in the background. your journal never restarts on its own; the new version starts the next time it does. to turn this off: 1your journal now updates with this installer, from where it is: 1your journal updates itself: once a day it checks for a new version and installs it in the background. the new version starts the next time your journal does. to turn this off: 11. Your journal was updated where it is, in 2, but this installer did not take it over. Once the problem above is fixed, run the same 3 command again.your package manager
SOLSTONE_PACK_en_US
}
_sol_load_es_419() {
    _sol_pack_load <<'SOLSTONE_PACK_es_419'
  1) todo lo disponible (diario, app de escritorio)
  1) todo lo disponible (diario, app de escritorio, tmux)
  1) app del diario y app de solstone
  2) solo app del diario
  2) solo el diario
  3) solo la app de escritorio
  3) solo app de solstone
  3) solo la app de solstone (incluye la terminal, con o sin escritorio)
  4) solo tmux
se requiere un directorio de inicio para ejecutar el instaladorYa hay un diario instalado 1 Para obtener ayuda, consulta 2Ya hay un diario instalado desde un paquete 1 o 2 3 Para desinstalarlo con este instalador, ejecútalo primero con 4 para registrar la instalación y luego desinstálalo.Ya hay un diario instalado desde un paquete 1 o 2 3 Para actualizarlo con este instalador, ejecútalo con 4 en su lugar.Ya hay un diario instalado en 1 2Ya hay un diario instalado en 1 2 Para terminar o actualizar ese diario, ejecuta: 3también hay un paquete del diario instalado en esta computadoradespués de la configuración inicial, abre 12 y elige vincular un dispositivo para crear su enlace de vinculación.después de la configuración inicial, ejecuta 1 2 y elige vincular un dispositivo para crear su enlace de vinculación.después de la configuración inicial, ejecuta 1 2 en esta computadora, abre el enlace en la otra computadora en menos de un minuto y elige vincular un dispositivo para crear su enlace de vinculación.Todos los componentes seleccionados se instalaron correctamentequedó un recibo de paquete vacío en 1
una instalación existente del diario usa el arranque de bajo nivel del diario; actualízala con 1 21 2 y 3. No se cambió nada. Para resolverlo, sigue esta indicación: 4. Luego vuelve a ejecutar el instalador.Otra instalación de la plataforma mantiene bloqueado el directorio de instalación en 11 apareció durante la instalación; no se reemplazó nadaLa arquitectura 1 no es compatible con la plataforma de solstoneComponentes de mac disponibles: app del diario, app de solstoneLa versión del contrato de arranque 1 no es compatible (requiere >= 2)La revisión de arranque 1 no es compatible (requiere >= 2)1 no se puede combinar con 2 ni con 31 no puede contener caracteres de controlNo se puede instalar journal y cli a la vez (origen ambiguo)elige qué instalar con 1 2, 3, 4, 5 o 6. por ejemplo: 7elige qué instalar con 1 2, 3, 4 o 5. por ejemplo: 6elige 1 o 2El componente 1 figura como instalado tanto por la ruta de árbol como por la de paquetesEl componente 1 no está instalado; la actualización no instala nada nuevoEl componente 1 lo gestiona el administrador de paquetesEl componente 1 lo gestiona la instalación en el árbol de directorios1 contiene sintaxis de shell o de ruta no compatibleNo se pudo actualizar de forma atómica el enlace a la versión actual de 1No se pudo publicar de forma atómica el enlace al ejecutable 1No se pudo publicar de forma atómica el recibo de instalación del árbolNo se pudo crear un directorio de preparación protegido en 1No se pudo crear el destino del componente 1No se pudo crear el directorio público de binarios 1No se pudo crear el espacio de trabajo del instaladorNo se pudo crear el directorio del recibo del árbol 1No se pudo expulsar la imagen de disco verificada de 1No se pudo descartar el recibo de desinstalación vacío del árbolNo se pudo descargar y verificar 1. Revisa tu conexión o 2, luego vuelve a intentarlo.no se pudo descargar desde 1; revisa los errores anteriores y vuelve a intentarloNo se pudo extraer 1 en su destino direccionado por contenidoNo se pudo extraer el archivo comprimido 1 verificado.No se pudo instalar 1 en 2No se pudo guardar una copia del recibo de instalación antes de que este instalador pasara a gestionar la instalación del diario. No se cambió nada.No se pudo hacer ejecutable 1No se pudo hacer ejecutable el manejador de instalación de 1No se pudo hacer ejecutable el manejador de desinstalación de 1No se pudo montar la imagen de disco 1 descargadaNo se pudo preparar un punto de montaje para 1no se pudo preparar el entorno de ejecución del instaladorNo se pudo preservar la sección del recibo del paqueteno se pudo preservar la sección del recibo del paquete para 1No se pudo preservar la sección del recibo del paquete para 1No se pudo preservar la sección del recibo de 1No se pudo preservar la sección sin cambios del recibo de 1No se pudo proteger el espacio de trabajo del instaladorNo se pudo publicar el recibo del paqueteNo se pudo publicar el recibo de desinstalación del paqueteno se pudo publicar el recibo actualizado del paqueteNo se pudo publicar el encabezado del recibo del paqueteNo se pudo publicar el encabezado del recibo del árbolNo se pudo publicar el recibo de desinstalación del árbolNo se pudo consultar el paquete 1No se pudo consultar la identidad del paquete para 1No se pudo leer 1No se pudo leer la identidad del paquete para 1No se pudo leer el recibo del paqueteNo se pudieron leer los archivos que instaló el paquete 1.No se pudo registrar que falta el enlace 1No se pudo registrar la ruta existente 1No se pudo registrar el enlace existente 1no se pudo registrar el estado de 1No se pudo registrar la instalación pendiente del diarioNo se pudo quitar el recibo completado del árbol1. no se pudieron quitar los archivos de instalación incompletos en 2No se pudieron quitar los archivos que identifican la instalación del diarioNo se pudieron quitar las versiones instaladas del software del diariono se pudo quitar el paquete 1; revisa la salida anteriorNo se pudo quitar el enlace a la versión actual de 1No se pudo quitar las líneas 1 del diario de los archivos de inicio de tu shellNo se pudieron quitar los archivos de instalación de 1No se pudo quitar el enlace al ejecutable de 1No se pudo conservar el estado del recibo del paqueteno se pudo conservar el estado del recibo del paqueteNo se pudo preparar el enlace a la versión actual de 1no se pudo preparar el estado para revertir el manejadorNo se pudo preparar 1 en 2no se pudo preparar el entorno de ejecución del instaladorNo se pudo preparar el recibo del componente del paqueteNo se pudo preparar el recibo del paqueteNo se pudo preparar el archivo temporal para leer el recibo del paqueteNo se pudo preparar el estado de reversión del punteroNo se pudo preparar el enlace al ejecutable 1no se pudo preparar el recibo actualizado del paqueteno se pudo preparar la reversión del servicio para 1no se pudo preparar el estado de reversión del servicioNo se pudo preparar el encabezado del recibo del paqueteNo se pudo preparar el recibo de instalación pendiente del diarioNo se pudo preparar la sección del recibo de 1No se pudo preparar el recibo de instalación del árbolNo se pudo preparar el encabezado del recibo del árbol de directoriosNo se pudo preparar el recibo de desinstalación del árbolNo se pudieron verificar los archivos instalados de 1 con la versión firmada. Instala una versión más reciente.no se pudo escribir el entorno de ejecución del instaladorFalló la verificación criptográfica de 11 hace falta para instalar las apps de macLa ruta de la versión actual de 1 existe, pero no es un enlace simbólico que gestione la plataformaEl enlace a la versión actual de 1 no coincide con lo que indica su reciboEl hash del artefacto de la app de escritorio no es válidoFalta 1 en la entrada del artefacto de escritorioEl arreglo de artefactos de escritorio no es válidoEl hash de Cargo.lock de la app de escritorio no es válidoEl artefacto nativo de escritorio no coincide con la entrada de plataforma seleccionadaLa identidad nativa de escritorio no coincide con la entrada de plataforma seleccionadamanifiesto nativo de escritorioEl manifiesto nativo de escritorio contiene artefactos seleccionados duplicadosEl manifiesto nativo de escritorio no es válido (1)Al manifiesto nativo de escritorio le falta 1Al manifiesto nativo de escritorio le falta el artefacto seleccionadoEl valor de 1 del manifiesto nativo de escritorio no es compatiblefirma nativa de escritorioEl nombre de archivo seleccionado de escritorio no coincide con su ruta de productorLa ruta seleccionada de escritorio no es válida  - desktop: app de escritorio de solstone (rol: desktop, versión: 1)
El commit de origen de escritorio no es válidoimagen de disco 1solstone solo se actualiza hacia adelante (1 es anterior a 2). no se cambió nada. si pasaste 3, vuelve a ejecutar el instalador sin esa opción para instalar la última versión.descargafalló la descarga de 1; revisa los errores anteriores y vuelve a intentarlodescargando 11 hace falta para comparar versiones de paquetes de Debian1 hace falta para detectar si el administrador de paquetes gestiona la instalaciónEl ejecutable de 1 no coincide con lo que indica su reciboEl ejecutable de 1 no está registrado como parte de la instalaciónNo se encontró el ejecutable 1 en el árbol desempaquetadoSe esperaba un paquete de aplicación en 1No se pudo descargar 1Se requiere una raíz de paquete ficticia para la configuración inicial del diario1 del paquete 2 no coincide con la versión firmada.termina la configuración inicial: 1 2termina la configuración inicial: 12termina la configuración inicial en el navegador que acaba de abrirse. si lo cierras, ejecuta: 1 2desde otra computadora, reenvía los puertos del diario por 1:1 del paquete 2 falta o no es un archivo regular.no se pudo instalar el paquete 1; revisa la salida anteriorel esquema 1 solo se permite para hosts de loopback: 21 devolvió el estado 2 desde 3estado 1 2 al descargar 3host de 1 no aprobado: 2Fallo inyectado antes de actualizar el enlace a la versión actualInterrupción inyectada de la desinstalación del árbolinstalación completada.directorio de instalación: 1Falló el manejador de instalación de 1Falta el manejador de instalación de 1El recibo de instalación de 1 tiene el rol incorrectoEl recibo de instalación de 1 tiene un formato incorrectoEl recibo de instalación contiene más de una entrada de asignación para 1El recibo de instalación no es un archivo regular legibleinstalación interrumpida; no se reemplazó ninguna app existentese interrumpió la instalación. conserva los archivos instalados y los recibos antes de volver a intentarlola instalación se interrumpióHay archivos instalados sin un recibo que indique quién los gestionaEl paquete del diario instalado está registrado con el rol 1El paquete instalado 1 no tiene un recibo de paquete únicoEl paquete instalado 1 no coincide con el recibo previstoEl paquete instalado 1 no coincide con el recibo de la cargaEl paquete instalado 1 tiene una fase de recibo no válidaNo hay un recibo que indique quién gestiona el paquete instalado 1El paquete instalado 1 tiene la arquitectura inesperada 2La identidad del paquete instalado no coincidió con el candidato 1La versión instalada 2 del paquete 1 es más reciente que la versión candidata 3no hay un recibo de la plataforma para la instalación de 1. conserva los archivos instalados. no se pudo determinar si la plataforma los gestionano se pudo confirmar el verificador de actualizaciones 1 instalado para esta actualizaciónSelección de componente no válida '1'Selección de componente no válida '1' (para omitir el menú, ejecuta: 2; opciones: 3)Origen del instalador no válido: 1Origen de loopback no válido: 1Versión de plataforma no válida: 1Canal de lanzamiento no válido: 11 ya está instalado. se actualiza desde la propia app.1 no es un directorio de aplicaciones disponible'1' no es una de las opciones.
No se puede escribir en 1. descarga la app y muévela ahí con 2hace falta para que dos instalaciones no se puedan ejecutar a la vezhace falta para revisar cada descargahace falta para desempaquetar cada descargano se instaló desde 1no se puede leer su enlace a la versión actualsu enlace a la versión actual apunta fuera de su árbol de directoriossu recibo de instalación no registra la verificación de la firmasu recibo de instalación tiene un esquema no compatiblesu recibo de instalación no contiene exactamente un campo 1su recibo de instalación no es un archivo legiblesu recibo de instalación no es de una instalación de árbolsu recibo de instalación es demasiado grandesu recibo de instalación registra una versión no válidasu recibo de instalación registra un rol no compatible o un estado de configuración inicial no compatiblesu recibo de instalación no registra un canal de publicaciónsu comando del diario no informa la versión que figura en su recibo de instalaciónfalta el ejecutable del diariofalta el directorio de la versión o el enlace a la versión actualarchivo auxiliar de sumas de verificación del diarioEl archivo auxiliar de sumas de verificación del diario no coincide con la entrada de plataforma seleccionadaEl archivo auxiliar de sumas de verificación del diario no es válido (1)Falta la suma de verificación de 1 en el archivo auxiliar del diariofalló la desinstalación limpia del diarioel comando del diario no coincide con el árbol de instalación que le correspondeel enlace a la versión actual del diario no está registrado como parte de la instalaciónno se puede leer el enlace a la versión actual del diarioel enlace a la versión actual del diario apunta fuera de su árbol de instalaciónno existe el destino del enlace a la versión actual del diarioel recibo de instalación del diario no coincide con el estado instaladola instalación del diario no terminó. revisa la salida que aparece arribael lanzador del diario no coincide con el estado instaladola versión del lanzador del diario no coincide con su reciboLa revisión mínima del instalador de arranque del diario no es válidaEl mapa de archivos nativo del diario no coincide con la entrada de plataforma seleccionadaLa identidad nativa del diario no coincide con la entrada de plataforma seleccionadamanifiesto nativo del diarioEl manifiesto nativo del diario no es válido (1)Al manifiesto nativo del diario le falta 1Al manifiesto nativo del diario le falta el archivo obligatorio 1firma nativa del diariolos archivos de instalación del diario contienen un enlace simbólico no compatibleEl commit de la versión del diario no es válidoEl campo de versión 1 del diario no coincide con la entrada de plataforma seleccionadaLa identidad de la versión del diario no coincide con la entrada de plataforma seleccionadaEl hash del archivo de bloqueo de la versión del diario no es válidometadatos de la versión del diarioLos metadatos de la versión del diario no son válidos (1)El nombre de archivo seleccionado del diario no coincide con su ruta de productorLa ruta seleccionada del diario no es válidaLa configuración inicial del diario no terminó. Revisa la salida que aparece arriba. Cuando resuelvas el problema, vuelve a ejecutar el mismo comando 1. Si la instalación del modelo quedó incompleta, ejecuta primero 2 3.  - journal: diario de solstone (rol: journal/cli, versión: 1)
tu diario se abrirá en tu navegador. para instalar las bibliotecas de escritorio para su propia ventana, ejecuta 1.tu diario se abrirá en tu navegador. para usar la ventana del diario en esta computadora, instala el paquete de sistema de la app de escritorio de solstone con su perfil de AppArmor.La versión más reciente de la plataforma no es válidaLa respuesta que indica la versión más reciente tiene un formato incorrectomacos no aceptó la copia descargada de 1macos no aceptó la imagen de disco descargada de 1macos no aceptó la copia instalada de 1no se pudo determinar la versión de macosla versión de macos 1 no es compatiblela coordenada del catálogo del manifiesto no coincide con la coordenada pedidaen el manifiesto, 1 supera el máximo de dígitosen el manifiesto, 1 no es válidoEl manifiesto contiene claves duplicadas (1)Al manifiesto le falta el campo obligatorio 1El canal del manifiesto no coincide con el canal pedidoEl canal del manifiesto no es válidoLa revisión mínima del instalador en el manifiesto no es válidaEl ID de la clave de plataforma del manifiesto no coincide con el pin integradoEl ID de la clave de plataforma del manifiesto no es válidola versión de plataforma del manifiesto no coincide con la coordenada pedidala versión de plataforma del manifiesto no es válidala versión de protocolo del manifiesto debe ser 1El manifiesto fue rechazado por el analizador de lista blanca del esquema RFC 8785 (1)El manifiesto requiere la revisión mínima del instalador 1 (el instalador actual es la revisión 2)1 dejó de estar disponible durante la verificación. Vuelve a ejecutar el instalador.¿mover solstone para tmux a la app de solstone? responde 1 o 2: Redirección de varios saltos o código distinto de 200 (1) desde 2El identificador de la autoridad nativa 1 '2' no coincide con el pin esperado '3:4' para el componente desktopLa autoridad nativa 1 '2' no coincide con el pin esperado '3' del componente 41 necesita un valor1 necesita un valor; consulta 21 requiere la ruta absoluta a un directorio1 2 requiere 3, pero no se encontró. No se cambió nada. Omite 4 para que el instalador use su ruta de árbol predeterminada.Nisiguiente: abre solstone desde el menú de apps. la pestaña del diario encuentra un diario en esta computadora o acepta un enlace de vinculación de uno en otra computadora.No se eligió ningún componenteNo se eligió ningún componente (para saltar el menú, ejecuta: 1; opciones: 2)No se detectaron componentes instalados para actualizar1 2 ni 31. No se quitó nada de tu diario. 2 el mismo comando 3, y terminará de instalar el diario.Aviso: 1Aviso: 1 se instaló, pero su imagen de disco sigue montada.en esta computadora la app de solstone no recibe tu pantalla, tu audio ni la actividad de tu escritorio hasta que los actives en la app.Cuando se corrija el problema de arriba, ejecutacuando se corrija el problema de arriba, ejecutase necesita uno de ellos para descargar solstoneEl sistema operativo 1 no es compatible con solstoneo abre solstone desde el menú de apps: la pestaña del diario encuentra tu diario y puedes conectarte con un clic.El origen no está aprobado: 1el comando de paquete necesita aprobación antes de poder ejecutarseel plan del comando de paquete no se pudo usarel comando de paquete no fue aprobadoLa base de datos de paquetes no confirma la instalación de 1 que figura en el reciboLa identidad de 1 en la base de datos de paquetes no coincide con la de su reciboEl asistente de paquetes no pudo preparar la operación para 1Falló el PING del asistente de paquetesNo se encontró el script del asistente de paquetes en 1La identidad del paquete de 1 está malformadalas operaciones de paquete necesitan acceso de 1; ejecuta 2, luego vuelve a intentarlo, o usa la ruta de árbollas operaciones de paquete necesitan 1; instálalo o usa la ruta de árbolEl lanzador del diario que pertenece al paquete no está disponibleel lanzador 1 que administra el paquete no está disponibleLa consulta del paquete devolvió un estado no compatibleLa consulta del paquete devolvió una respuesta de ausencia con formato incorrectoLa consulta devolvió una identidad de paquete con formato incorrectoLa consulta del paquete devolvió una salida con formato incorrectoEl recibo del paquete de 1 no coincide con la ruta de este hostEl recibo del paquete de 1 tiene un formato incorrectoEl recibo del paquete de 1 no está confirmado por la base de datos de paquetesEl recibo del paquete no es un archivo regular legibleEl paquete 1 sigue instaladola ruta de paquete requiere 1; instálalo o usa la ruta de árbolEl estado del paquete de 1 no tiene recibo de propiedadrevisa el estado del paquete de 1 con 2El directorio de archivos de 1 no pertenece a la instalacióncatálogo de la plataformafirma de la plataformavista previa completa; no se hicieron cambios.vista previa completa; no se hicieron cambiosEl origen del instalador de producción debe ser 1La ruta pública 1 existe, pero no es un enlace simbólico administrado por la plataformaEl enlace público de 1 no coincide con su recibo1. la recuperación está incompleta. conserva los archivos y los recibos para que se puedan revisarLa respuesta de redirección de 1 no incluye el encabezado LocationCambio de esquema o de autoridad en la redirección prohibidoreemplaza 1 y 2 con el usuario 3 y la dirección de esta computadora, y deja esa terminal abierta. el segundo puerto deja que un agente en esta computadora termine de conectarse desde el navegador de tu otra computadora.reemplaza 1 y 2 con el usuario 3 y la dirección de esta computadora. deja esa terminal abierta y luego abre 45 en la otra computadora. el segundo puerto deja que un agente en esta computadora termine de conectarse desde ese navegador.la respuesta de 1 supera 2 bytesSe necesita 1 para saber a qué paquete pertenecen los archivosEjecutaejecutaejecuta el instalador como la persona que va a usar solstone, o pasa 1 y configura los servicios como esa personavuelve a ejecutar el mismo comando 1.¿ejecutar este comando de paquete? responde 1 o 2el manifiesto de esquema 1 no debe contener 1al manifiesto de esquema 2 le falta 1la versión del manifiesto de esquema 2 debe ser igual a components.journal.versionElige 1-3, o pulsa 1 solo para la app del diario: Elige los componentes por número (1-3), o pulsa 1 solo para el diario: Elige los componentes por número (1-4), o pulsa 1 solo para el diario: el binario seleccionado no está disponible para quitar el servicio de 1Los componentes seleccionados se desinstalaron correctamenteLas apps de mac seleccionadas se instalaron correctamente. Ábrelas para terminar la configuración inicial y recibir actualizaciones.falló la operación de servicio de 1; mira los diagnósticos de arribaNo se pudo quitar el servicio de 1se omitió la configuración y el inicio del servicio (1).1 no coincide para 2 (se esperaba 3, se obtuvo 4)
solstone para linux:

solstone para mac:
solstone para tmux no se pudo mover a la app de solstone; se dejó en su lugarsolstone para tmux todavía no se movió; vuelve a ejecutar la actualización más tardese conservó solstone para tmux; no se aprobó el trasladosolstone para tmux se movió a la app de solstone, pero no se pudo quitar la instalación anteriorsolstone para tmux no se movió: no se pudo guardar una configuración que necesitasolstone para tmux no se trasladó a la app de solstone. para trasladarlo, ejecuta este instalador con tu cuenta, no como root.solstone para tmux no se movió a la app de solstone: el traslado todavía no está disponible en esta computadora.solstone para tmux no se movió a la app de solstone: no se pudo crear 12solstone en macos requiere Apple SiliconCatálogo de la plataforma de solstone:
solstone requiere macos 15 o posteriorfalló la autenticación de 1la terminal forma parte de la app de solstone. elige desktopel mecanismo de prueba provocó un error al actualizar el recibo global de paquetesEsa opción solo aplica a instalaciones de linuxno se pudo abrir el navegador. abre el enlace de configuración inicial de arriba.no se pudo abrir el navegador. ejecuta el comando de arriba.la app de escritorio no está disponible para 1La copia descargada de 1 tiene una firma de código no válidaLa copia descargada de 1 tiene un identificador de paquete incorrectoLa copia descargada de 1 tiene un equipo de firma incorrectoNo se pudo leer la identidad de firma de la copia descargada de 1La imagen de disco descargada de 1 tiene una firma no válidaLos archivos instalados por el paquete 1 no corresponden a la versión firmada.La copia instalada de 1 tiene una firma de código no válidaLa copia instalada de 1 tiene un identificador de paquete incorrectoLa copia instalada de 1 tiene un equipo de firma incorrectoNo se pudo leer la identidad de firma de la copia instalada de 1no se pudo identificar el diario en 1, así que este instalador no se hizo cargo: 2. No se cambió nada. Para obtener ayuda, consulta 3el diario en 1 sigue el canal 2. Para mantenerlo ahí, vuelve a ejecutar el mismo comando con 3 4. No se cambió nada.el diario en 1 está instalado como 2. Para actualizarlo, vuelve a ejecutar el mismo comando con 3 4. No se cambió nada.el diario en 1 lo instaló el instalador propio del diario. Para quitarlo con este instalador, ejecuta primero este instalador con 2, que se hace cargo del diario donde está, y luego quítalo. No se cambió nada.1. El diario se instaló y está listo para usarse, pero este instalador no pudo registrar la instalación. Cuando se corrija el problema de arriba, vuelve a ejecutar el mismo comando 2 para registrarla.El instalador del diario no verificó los archivos existentes.El diario está instalado, pero la instalación de su modelo no terminó. No se quitó nada de tu diario. Para terminarla, ejecuta: 1 2, y luego 31. El diario no se instaló, así que 2 el mismo comando 3.El instalador de apps de mac no quita appsEl instalador de apps de mac usa el canal de publicación actualLas apps de mac se actualizan solas; abre cada app para actualizarlaLa redirección de la descarga para mac tiene un formato incorrectoLa descarga de mac se redirigió fuera de su canal de publicación aprobadoLa base de datos de paquetes lista algo distinto de un archivo para el paquete 1: 2.1el paquete 2 no coincide con la versión firmada.El paquete 1 de esta computadora es para 2, y esta versión es para 3.El paquete 1 de esta computadora, 2, es más nuevo que esta versión.El paquete 1 de esta computadora no está instalado por completo. Revísalo con 2 primero.el paquete 1 de esta computadora ahora se actualiza con este instalador.la app de solstone todavía no se puede iniciar en esta computadora, porque necesita bibliotecas que no están instaladas1. instálalas con 2 y luego vuelve a ejecutar el mismo comando.la app de solstone no pudo hacerse cargo de solstone para tmux: 1la app de solstone no pudo hacerse cargo de solstone para tmux (código de salida 1)la versión que selecciona no coincide con su recibo de instalaciónla versión que selecciona no coincide con su registro de versiónla versión que selecciona tiene un registro de hash no válidola versión que selecciona no tiene un registro de 1la versión que selecciona no es un directorio realluego abre solstone desde el menú de apps: la pestaña del diario encuentra tu diario y puedes conectarte con un clic.luego ejecuta 1 2 en esta computadora para que muestre un enlace. abre ese enlace en la otra computadora en menos de un minuto.esta computadora tiene una segunda instalación del diario en 1, del instalador propio del diario, así que este instalador no va a cambiar ninguna de las dos. No se cambió nada. Para obtener ayuda, consulta 21. este instalador no pudo restaurar su recibo de instalación en 21 Este instalador no se hizo cargo. No se cambió nada.1. Este instalador no se hizo cargo de tu diario, que funciona como antes, en 2. 3 el mismo comando 4 para volver a intentarlo.esto instala la app de solstone, traslada solstone para tmux a la app y quita solstone para tmux. lo que tenga en espera llega a tu diario a través de la app de solstone. lo que no se pueda enviar se queda en esta computadora.esto traslada solstone para tmux a la app de solstone y quita solstone para tmux. lo que tenga en espera llega a tu diario a través de la app de solstone. lo que no se pueda enviar se queda en esta computadora. si la app de solstone todavía no está vinculada, se vincula con el diario que usa solstone para tmux.Esta versión no puede verificar el programa del diario instalado. Para verificar la instalación actual, usa el instalador del diario de 1 con el prefijo instalado, el rol y la versión del diario de su recibo de instalación.Esta versión no tiene inventario de archivos para el paquete 1.El inventario de archivos de esta versión para el paquete 1 no se puede usar.El hash del artefacto de tmux no es válidoA una entrada de los artefactos de tmux le falta 1El arreglo de artefactos de tmux no es válidomanifiesto de suma de verificación de tmuxEl manifiesto de suma de verificación de tmux no es válido (1)Al manifiesto de suma de verificación de tmux le falta 1firma de suma de verificación de tmuxEl hash del ejecutable de tmux no es válidoLa identidad del ejecutable de tmux no coincide con la entrada de plataforma seleccionadaLa identidad nativa de tmux no coincide con la entrada de plataforma seleccionadaEl hash del artefacto seleccionado de tmux no coincide con las sumas de verificación firmadasEl nombre de archivo seleccionado de tmux no coincide con su ruta de productorLa ruta seleccionada de tmux no es válida  - tmux: integración de tmux de solstone (rol: tmux, versión: 1)
El commit del código fuente de tmux no es válidoEl artefacto de destino de tmux no coincide con la entrada de plataforma seleccionadamanifiesto de destino de tmuxEl manifiesto de destino de tmux contiene artefactos seleccionados duplicadosEl hash del manifiesto de destino de tmux no coincide con las sumas de verificación firmadasEl manifiesto de destino de tmux no es válido (1)Al manifiesto de destino de tmux le falta 1Al manifiesto de destino de tmux le falta el artefacto seleccionadoEl valor de 1 del manifiesto de destino de tmux no es compatiblepara agregar la app de solstone en esta computadora, ejecuta:para terminar la configuración inicial, abre la dirección de tu diario con 1 al final, por lo general 2.para recibir actualizaciones con el actualizador de tu sistema, agrega el repositorio de solstone: 1No se puede escribir en el directorio de recibos del árbol 1El recibo del árbol de 1 contiene una ruta de ejecutable no seguraEl recibo del árbol de 1 contiene un destino no seguroEl recibo del árbol de 1 no coincide con el estado instaladoel recibo del árbol de 1 tiene una política de servicio no válidaEl recibo del árbol de 1 está incompletoal recibo del árbol de 1 le falta la política de servicioEl recibo de instalación en árbol de 1 apunta fuera de las rutas que administraLa ruta del recibo del árbol no es un archivo regular legibleLa ruta del recibo del árbol 1 no es un archivo regularEl estado del árbol de 1 cambió antes de la instalaciónEl estado del árbol de 1 no tiene recibo de propiedadEl estado del árbol de 1 está incompletoel paquete sin configurar 1 no coincide con la instalación pendienteel paquete 1 está sin configurar y no tiene una instalación pendiente que coincida. revisa el estado con 2desinstalación completa.Falló el manejador de desinstalación de 1Falta el manejador de desinstalación de 1Argumento desconocido: 1Ruta desconocida: 1Componente no reconocido: 1Componente de mac no reconocido: 1Arquitectura no compatible con la app de escritorio: 1Arquitectura no compatible para tmux: 1valor de 1 no compatible: 2Esquema de URL no compatible: 1actualización completa.La URL contiene un fragmento prohibido: 1La URL contiene userinfo prohibido: 1para usar las apps en esta shell: 1El manifiesto no incluye la variante 1 de 2 para 3Verifica la instalación del diario antes de quitarla.se encontraronno se encontróNo se pudo mover 1 a su ubicación finalsin el registro de este instalador, así que este instalador no lo va a cambiar. No se cambió nada.tu diario y la app de solstone se actualizan por su cuenta: una vez al día buscan una versión nueva y la instalan en segundo plano. tu diario nunca se reinicia por su cuenta; la versión nueva arranca la próxima vez que el diario se inicia. para desactivar esto: 1tu diario ahora se actualiza con este instalador, desde donde está: 1tu diario se actualiza por su cuenta: una vez al día busca una versión nueva y la instala en segundo plano. la versión nueva arranca la próxima vez que tu diario se inicia. para desactivar esto: 11. Tu diario se actualizó en su ubicación actual, 2, pero el instalador no se hizo cargo de él. Cuando se corrija el problema de arriba, vuelve a ejecutar el mismo comando 3.tu administrador de paquetes
SOLSTONE_PACK_es_419
}
_sol_load_de() {
    _sol_pack_load <<'SOLSTONE_PACK_de'
  1) alles Verfügbare (Journal, Desktop-App)
  1) alles Verfügbare (Journal, Desktop-App, tmux)
  1) Journal-App und solstone-App
  2) nur Journal-App
  2) nur journal
  3) nur die Desktop-App
  3) nur solstone-App
  3) nur die solstone-App (inklusive Terminal, mit oder ohne Desktop-Umgebung)
  4) nur tmux
für das Ausführen des Installationsprogramms ist ein Home-Verzeichnis erforderlichEin Journal ist bereits installiert 1 Hilfe findest du unter 2Ein Journal ist bereits aus einem 1- oder 2-Paket installiert 3 Starte das Installationsprogramm zuerst mit 4, um die Installation zu vermerken. Danach kannst du das Journal damit deinstallieren.Ein Journal ist bereits aus einem 1- oder 2-Paket installiert 3 Um es mit diesem Installationsprogramm zu aktualisieren, führe es stattdessen mit 4 aus.Ein Journal ist bereits in 1 installiert 2Ein Journal ist bereits in 1 installiert 2 Um dieses Journal fertigzustellen oder zu aktualisieren, führe aus: 3ein Journal-Paket ist auch auf diesem Computer installiertnach der Ersteinrichtung öffne 12 und wähle Gerät koppeln, um seinen Kopplungslink zu erzeugen.nach der Ersteinrichtung führe 1 2 aus und wähle Gerät koppeln, um seinen Kopplungslink zu erzeugen.nach der Ersteinrichtung führe 1 2 auf diesem Computer aus, öffne den Link auf dem anderen Computer innerhalb einer Minute und wähle Gerät koppeln, um seinen Kopplungslink zu erzeugen.Alle ausgewählten Komponenten wurden erfolgreich installiertein leerer Paketbeleg wurde unter 1 zurückgelassen
eine vorhandene Journal-Installation nutzt den systemnahen Bootstrap des Journals. aktualisiere sie mit 1 21 2 und 3. Nichts wurde geändert. Zum Beheben: 4, führe dann das Installationsprogramm erneut aus.Eine andere Plattforminstallation hält die Sperre für das Installationsverzeichnis unter 11 erschien während der Installation; nichts wurde ersetztArchitektur 1 wird von der solstone-Plattform nicht unterstütztVerfügbare Mac-Komponenten: Journal-App, solstone-AppVersion 1 des Bootstrap-Vertrags wird nicht unterstützt (erforderlich: >= 2)Bootstrap-Revision 1 wird nicht unterstützt (erfordert >= 2)1 lässt sich nicht mit 2 oder 3 kombinieren1 darf keine Steuerzeichen enthaltenjournal und cli lassen sich nicht gleichzeitig installieren (Quelle mehrdeutig)wähle mit 1 2, 3, 4, 5 oder 6, was installiert werden soll. zum Beispiel: 7wähle mit 1 2, 3, 4 oder 5, was installiert werden soll. zum Beispiel: 6wähle 1 oder 2Komponente 1 wird sowohl von der Installation im Verzeichnisbaum als auch von der Paketinstallation beanspruchtKomponente 1 ist nicht installiert; die Aktualisierung installiert nichts NeuesKomponente 1 wird von der Paketverwaltung verwaltetKomponente 1 wird über die Installation im Verzeichnisbaum verwaltet1 enthält nicht unterstützte Shell- oder PfadsyntaxDer Link auf die aktuelle Version von 1 konnte nicht atomar aktualisiert werdenDer öffentliche Link zum Programm 1 konnte nicht atomar gesetzt werdenDer Installationsbeleg für den Verzeichnisbaum konnte nicht atomar veröffentlicht werdenDas geschützte Verzeichnis für die Installationsvorbereitung konnte in 1 nicht angelegt werdenDas Zielverzeichnis für die Komponente konnte nicht angelegt werden: 1Das öffentliche Programmverzeichnis konnte nicht angelegt werden: 1Das Arbeitsverzeichnis des Installationsprogramms konnte nicht angelegt werdenDas Belegverzeichnis für die Installation im Verzeichnisbaum konnte nicht angelegt werden: 1Das überprüfte Disk-Image für 1 konnte nicht ausgeworfen werdenDer leere Deinstallationsbeleg für den Verzeichnisbaum konnte nicht verworfen werden1 konnte nicht heruntergeladen und überprüft werden. Prüfe deine Verbindung oder 2, dann versuch es noch einmal.Download von 1 fehlgeschlagen; prüfe eventuelle Fehler oben und versuch es noch einmalDas Archiv 1 konnte nicht in das inhaltsadressierte Zielverzeichnis entpackt werdenDas überprüfte Archiv für 1 konnte nicht entpackt werden.1 konnte nicht in 2 installiert werdenVor der Übernahme der Journal-Installation konnte keine Kopie des Installationsbelegs gesichert werden. Nichts wurde geändert.1 konnte nicht ausführbar gemacht werdenDas Installationsskript für 1 konnte nicht ausführbar gemacht werdenDas Deinstallationsskript für 1 konnte nicht ausführbar gemacht werdenDas heruntergeladene Disk-Image für 1 konnte nicht eingebunden werdenFür 1 konnte kein Einhängepunkt vorbereitet werdendie Laufzeitumgebung des Installationsprogramms konnte nicht vorbereitet werdenDer Abschnitt im Paketbeleg konnte nicht beibehalten werdender Paketbelegabschnitt für 1 konnte nicht beibehalten werdenDer Paketbelegabschnitt für 1 konnte nicht beibehalten werdenDer Belegabschnitt für 1 konnte nicht beibehalten werdenDer unveränderte Belegabschnitt für 1 konnte nicht beibehalten werdenDas Arbeitsverzeichnis des Installationsprogramms konnte nicht geschützt werdenDer Paketbeleg konnte nicht veröffentlicht werdenDer Deinstallationsbeleg des Pakets konnte nicht veröffentlicht werdender aktualisierte Paketbeleg konnte nicht veröffentlicht werdenDer Kopf des Paketbelegs konnte nicht veröffentlicht werdenDer Kopf des Belegs für die Installation im Verzeichnisbaum konnte nicht veröffentlicht werdenDer Deinstallationsbeleg für den Verzeichnisbaum konnte nicht veröffentlicht werdenPaket 1 konnte nicht abgefragt werdenDie Paketkennung für 1 konnte nicht abgefragt werden1 konnte nicht gelesen werdenDie Paketidentität für 1 konnte nicht gelesen werdenDer Paketbeleg konnte nicht gelesen werdenDie Dateien, die das Paket 1 installiert hat, konnten nicht gelesen werden.Es konnte nicht vermerkt werden, dass der Link 1 fehltDer vorhandene Pfad 1 konnte nicht vermerkt werdenDer vorhandene Link 1 konnte nicht vermerkt werdender 1-Zustand konnte nicht vermerkt werdenDie ausstehende Journal-Installation konnte nicht vermerkt werdenDer abgeschlossene Beleg für die Installation im Verzeichnisbaum konnte nicht entfernt werden1. die unvollständigen Installationsdateien unter 2 konnten nicht entfernt werdenDie Verweise zur Zuordnung der Journal-Installation konnten nicht entfernt werdenDie installierten Versionen der Journal-Software konnten nicht entfernt werdenPaket 1 konnte nicht entfernt werden; prüfe eventuelle Ausgaben obenDer Link auf die aktuelle Version von 1 konnte nicht entfernt werdenDie 1-Zeilen des Journals konnten nicht aus deinen Shell-Startdateien entfernt werdenDie Installationsdateien von 1 konnten nicht entfernt werdenDer öffentliche 1-Zeiger konnte nicht entfernt werdenDer Zustand des Paketbelegs konnte nicht beibehalten werdender Zustand des Paketbelegs konnte nicht beibehalten werdenDer aktuelle Zeiger für 1 konnte nicht bereitgestellt werdender Zustand für das Zurücksetzen des Handlers konnte nicht bereitgestellt werden1 konnte nicht in 2 bereitgestellt werdendie Laufzeitumgebung des Installationsprogramms konnte nicht bereitgestellt werdenDer Paketkomponentenbeleg konnte nicht bereitgestellt werdenDer Paketbeleg konnte nicht bereitgestellt werdenDie temporäre Datei zum Einlesen des Paketbelegs konnte nicht vorbereitet werdenDer Zustand für das Zurücksetzen des Zeigers konnte nicht bereitgestellt werdenDer öffentliche Zeiger für 1 konnte nicht bereitgestellt werdender aufgefrischte Paketbeleg konnte nicht bereitgestellt werdendie Wiederherstellung des Dienstes für 1 konnte nicht vorbereitet werdender Zustand für die Wiederherstellung des Dienstes konnte nicht vorbereitet werdenDer Kopf des Paketbelegs konnte nicht bereitgestellt werdenDer ausstehende Journal-Beleg konnte nicht bereitgestellt werdenDer 1-Belegabschnitt konnte nicht bereitgestellt werdenDer Installationsbeleg für den Verzeichnisbaum konnte nicht bereitgestellt werdenDer Kopf des Belegs für die Installation im Verzeichnisbaum konnte nicht bereitgestellt werdenDer Deinstallationsbeleg für den Verzeichnisbaum konnte nicht bereitgestellt werdenDie installierten Dateien von 1 konnten nicht anhand des signierten Releases überprüft werden. Installiere ein neueres Release.die Laufzeitumgebung des Installationsprogramms konnte nicht geschrieben werdenDie kryptografische Überprüfung für 1 ist nicht gelungen1 ist erforderlich, um die Mac-Apps zu installierenDer aktuelle Pfad für 1 existiert, ist aber kein plattformverwalteter SymlinkDer Link auf die aktuelle Version von 1 stimmt nicht mit dem Installationsbeleg übereinDer Digest des Desktop-App-Artefakts ist ungültigIm Eintrag zum Desktop-App-Artefakt fehlt 1Das Array der Artefakte der Desktop-App ist ungültigDer Digest der Cargo.lock-Datei der Desktop-App ist ungültigDas native Artefakt der Desktop-App stimmt nicht mit dem ausgewählten Plattformeintrag übereinDie native Kennung der Desktop-App stimmt nicht mit dem ausgewählten Plattformeintrag übereinnatives Manifest der Desktop-AppDas native Manifest der Desktop-App enthält doppelte Einträge für ausgewählte ArtefakteDas native Manifest der Desktop-App ist ungültig (1)Im nativen Manifest der Desktop-App fehlt 1Im nativen Manifest der Desktop-App fehlt das ausgewählte Artefakt1 des nativen Manifests der Desktop-App wird nicht unterstütztnative Signatur der Desktop-AppDer ausgewählte Dateiname für die Desktop-App passt nicht zur Route des ErstellersDie für die Desktop-App ausgewählte Route ist ungültig  - desktop: solstone-Desktop-App (Rolle: desktop, Version: 1)
Der Quell-Commit der Desktop-App ist ungültig1-Disk-Imagesolstone lässt sich nur auf neuere Versionen aktualisieren (1 ist älter als 2). nichts wurde geändert. wenn du 3 übergeben hast, führe das Installationsprogramm ohne diese Option erneut aus, um das neueste Release zu installieren.DownloadDownload von 1 fehlgeschlagen; prüfe eventuelle Fehler oben und versuch es noch einmal1 wird heruntergeladen1 ist erforderlich, um Debian-Paketversionen zu vergleichen1 ist erforderlich, um zu erkennen, ob die Paketverwaltung die Installation verwaltetDie Programmdatei für 1 stimmt nicht mit ihrem Beleg übereinDie Programmdatei für 1 ist keiner Installation zugeordnetProgrammdatei 1 im entpackten Verzeichnisbaum nicht gefundenUnter 1 wurde ein App-Bundle erwartet1 konnte nicht heruntergeladen werdenFür die Einrichtung des Journals ist ein simuliertes Paket-Stammverzeichnis erforderlich1 aus dem Paket 2 stimmt nicht mit dem signierten Release überein.Ersteinrichtung abschließen: 1 2Ersteinrichtung abschließen: 12schließe die Ersteinrichtung in dem Browser ab, der gerade geöffnet wurde. wenn du ihn schließt, führe aus: 1 2von einem anderen Computer leite die Ports des Journals über 1 weiter:1 aus dem Paket 2 fehlt oder ist keine reguläre Datei.Paket 1 konnte nicht installiert werden; prüfe eventuelle Ausgaben obenDas URL-Schema 1 ist nur für Loopback-Hosts zulässig: 21-Status 2 von 31-Status 2 beim Herunterladen von 31-Host nicht genehmigt: 2Injizierter Fehlschlag vor Veröffentlichung des aktuellen ZeigersInjizierte Unterbrechung der Deinstallation im VerzeichnisbaumInstallation abgeschlossen.Installationsverzeichnis: 1Das Installationsskript für 1 ist fehlgeschlagenDas Installationsskript für 1 fehltDer Installationsbeleg für 1 hat die falsche RolleDer Installationsbeleg für 1 ist fehlerhaftDer Installationsbeleg enthält mehrere Zuordnungseinträge für 1Der Installationsbeleg ist keine lesbare reguläre DateiInstallation unterbrochen; keine vorhandene App wurde ersetztInstallation unterbrochen; bewahre die installierten Dateien und Belege auf, bevor du es erneut versuchstInstallation wurde unterbrochenInstallierte Dateien sind ohne Zugehörigkeitsbeleg vorhandenInstalliertes journal-Paket gehört zur Rolle 1Installiertes Paket 1 hat keinen eindeutigen PaketbelegInstalliertes Paket 1 stimmt nicht mit dem vorgesehenen Beleg übereinInstalliertes Paket 1 stimmt nicht mit dem Nutzdatenbeleg übereinInstalliertes Paket 1 hat eine ungültige BelegphaseInstalliertes Paket 1 hat keinen ZugehörigkeitsbelegInstalliertes Paket 1 hat unerwartete Architektur 2Identität des installierten Pakets stimmte nicht mit dem Kandidaten 1 übereinDie installierte Version 2 des Pakets 1 ist neuer als die vorgesehene Version 3für die Installation von 1 fehlt der Plattformbeleg. bewahre die installierten Dateien auf. ob die Plattform sie verwaltet, lässt sich nicht feststellendie installierte 1-Prüfinstanz für Aktualisierungen konnte für diese Aktualisierung nicht bestätigt werdenUngültige Komponentenauswahl '1'Ungültige Komponentenauswahl '1' (um das Menü zu überspringen, führe aus: 2; Möglichkeiten: 3)Ungültige Download-Quelle für das Installationsprogramm: 1Ungültiger Loopback-Ursprung: 1Ungültige Plattformversion: 1Ungültiger Release-Kanal: 11 ist bereits installiert. Aktualisierungen laufen über die App selbst.1 ist kein verfügbares Anwendungsverzeichnis'1' gehört nicht zu den Möglichkeiten.
1 ist nicht beschreibbar; lade die App herunter und verschiebe sie mit 2 dorthines ist erforderlich, damit zwei Installationen nicht gleichzeitig laufen könnenes ist erforderlich, um jeden Download zu prüfenes ist erforderlich, um jeden Download zu entpackenes wurde nicht aus 1 installiertder Link auf die aktuelle Version lässt sich nicht lesender Link auf die aktuelle Version zeigt aus dem zugehörigen Verzeichnisbaum hinausder zugehörige Installationsbeleg verzeichnet keine Signaturprüfungder zugehörige Installationsbeleg hat ein nicht unterstütztes Schemader zugehörige Installationsbeleg enthält nicht genau ein Feld 1der zugehörige Installationsbeleg ist keine lesbare Dateider zugehörige Installationsbeleg ist nicht für eine Installation im Verzeichnisbaumder zugehörige Installationsbeleg ist zu großder zugehörige Installationsbeleg verzeichnet eine ungültige Versionder zugehörige Installationsbeleg verzeichnet eine nicht unterstützte Rolle oder einen nicht unterstützten Einrichtungszustandder zugehörige Installationsbeleg verzeichnet keinen Release-Kanalder zugehörige journal-Befehl meldet die Version in seinem Installationsbeleg nichtder zugehörige journal-Befehl fehltdas Versionsverzeichnis oder der Link auf die aktuelle Version fehltjournal-Prüfsummen-Sidecarjournal-Prüfsummen-Sidecar stimmt nicht mit dem ausgewählten Plattformeintrag übereinjournal-Prüfsummen-Sidecar ist ungültig (1)Dem journal-Prüfsummen-Sidecar fehlt die erforderliche Datei 1saubere journal-Deinstallation ist nicht gelungenjournal-Befehl stimmt nicht mit dem zugehörigen Verzeichnisbaum übereinder Link auf die aktuelle Journal-Version gehört nicht zur Installationaktueller journal-Zeiger ist nicht lesbarder Link auf die aktuelle Journal-Version zeigt aus dem zugehörigen Verzeichnisbaum hinausdas Ziel des Links auf die aktuelle Journal-Version fehltjournal-Installationsbeleg stimmt nicht mit dem Installationszustand übereinjournal-Installation wurde nicht abgeschlossen; sieh dir ihre Ausgabe oben anjournal-Starter stimmt nicht mit dem Installationszustand übereinjournal-Starter-Version stimmt nicht mit ihrem Beleg übereinjournal-Mindest-Bootstrap-Revision ist ungültigDie native Dateizuordnung des Journals stimmt nicht mit dem ausgewählten Plattformeintrag übereinDie native Kennung des Journals stimmt nicht mit dem ausgewählten Plattformeintrag übereinnatives Manifest des JournalsDas native Manifest des Journals ist ungültig (1)Im nativen Manifest des Journals fehlt 1Im nativen Manifest des Journals fehlt die erforderliche Datei 1native Signatur des Journalsdie Installationsdateien des Journals enthalten einen nicht unterstützten symbolischen Linkjournal-Release-Commit ist ungültigjournal-Release-Feld 1 stimmt nicht mit dem ausgewählten Plattformeintrag übereinjournal-Release-Identität stimmt nicht mit dem ausgewählten Plattformeintrag übereinjournal-Release-Lock-Digest ist ungültigjournal-Release-Metadatenjournal-Release-Metadaten sind ungültig (1)Ausgewählter journal-Dateiname stimmt nicht mit seiner Erzeugerroute übereinAusgewählte journal-Route ist ungültigjournal-Ersteinrichtung wurde nicht abgeschlossen; sieh dir ihre Ausgabe oben an. Sobald das Problem behoben ist, führe denselben 1-Befehl erneut aus. Wenn die Modellinstallation nicht abgeschlossen wurde, führe zuerst 2 3 aus.  - journal: solstone-Journal (Rolle: journal/cli, Version: 1)
dein Journal öffnet sich im Browser. um die Desktop-Bibliotheken für sein eigenes Fenster zu installieren, führe 1 aus.dein Journal öffnet sich im Browser. um das Journalfenster auf diesem Computer zu nutzen, installiere das Systempaket der solstone-Desktop-App mit seinem AppArmor-Profil.Neueste Plattformversion ist ungültigDie Antwort mit der neuesten Version hat ein ungültiges FormatmacOS hat die heruntergeladene 1 nicht akzeptiertmacOS hat das heruntergeladene 1-Disk-Image nicht akzeptiertmacOS hat die installierte 1 nicht akzeptiertmacOS-Version konnte nicht ermittelt werdenmacOS-Version 1 wird nicht unterstütztKatalogkoordinate des Manifests stimmt nicht mit der angeforderten Koordinate überein1 im Manifest hat zu viele Stellen1 im Manifest ist ungültigManifest enthält doppelte Schlüssel (1)Dem Manifest fehlt das erforderliche Feld 1Der Release-Kanal im Manifest stimmt nicht mit dem angeforderten Kanal übereinDer Release-Kanal im Manifest ist ungültigMindestrevision des Installationsprogramms im Manifest ist ungültigPlattformschlüssel-ID des Manifests stimmt nicht mit dem eingebetteten Pin übereinPlattformschlüssel-ID des Manifests ist ungültigPlattformversion des Manifests stimmt nicht mit der angeforderten Koordinate übereinPlattformversion des Manifests ist ungültigdie Protokollversion des Manifests muss 1 seinManifest vom Parser der Schema-Positivliste nach RFC 8785 abgelehnt (1)Das Manifest erfordert mindestens Revision 1 des Installationsprogramms. aktuell ist Revision 2 in Gebrauch.1 war während der Prüfung plötzlich nicht mehr verfügbar. Führe das Installationsprogramm erneut aus.solstone für tmux in die solstone-App verschieben? antworte 1 oder 2: Mehrstufige Weiterleitung oder Nicht-200-Code (1) von 2Die Kennung 1 der nativen Prüfinstanz, '2', stimmt nicht mit dem erwarteten Pin '3:4' für die Komponente desktop übereinDie Kennung 1 der nativen Prüfinstanz, '2', stimmt nicht mit dem erwarteten Pin '3' für die Komponente 4 überein1 braucht einen Wert1 braucht einen Wert; siehe 21 braucht einen absoluten Verzeichnispfad1 2 setzt 3 voraus. Das Programm fehlt. Es wurde nichts geändert. Lass 4 weg, damit das Installationsprogramm standardmäßig im Verzeichnisbaum installiert.Wederals Nächstes: öffne solstone über dein App-Menü. der Journal-Tab dort findet ein Journal auf diesem Computer oder nimmt einen Kopplungslink von einem auf einem anderen Computer.Es wurden keine Komponenten ausgewähltEs wurden keine Komponenten ausgewählt (um das Menü zu überspringen, führe 1 aus. Optionen: 2)Es wurden keine installierten Komponenten für die Aktualisierung erkannt1 2 noch 31. Nichts in deinem Journal wurde entfernt. 2 denselben 3-Befehl erneut aus, um die Installation des Journals abzuschließen.Hinweis: 1Hinweis: 1 wurde installiert, aber das zugehörige Disk-Image bleibt eingehängt.auf diesem Computer nimmt die solstone-App deinen Bildschirm, dein Audio oder deine Desktop-Aktivität nicht entgegen, bis du sie in der App einschaltest.Sobald das oben genannte Problem behoben ist, führeSobald das oben genannte Problem behoben ist, führeeines davon ist erforderlich, um solstone herunterzuladenBetriebssystem 1 wird von solstone nicht unterstütztoder öffne solstone über dein App-Menü: der Journal-Tab dort findet dein Journal, und ein Klick stellt die Verbindung her.Ursprung ist nicht genehmigt: 1der Paketbefehl muss vor der Ausführung genehmigt werdenPlan des Paketbefehls war nicht verwendbarPaketbefehl wurde nicht genehmigtPaketdatenbank bestätigt den Nutzdatenbeleg für 1 nichtDie Identität von 1 in der Paketdatenbank stimmt nicht mit dem zugehörigen Beleg übereinDer Pakethelfer konnte die Paketoperation für 1 nicht vorbereitenPING beim Pakethelfer fehlgeschlagenSkript des Pakethelfers unter 1 nicht gefundenPaketidentität für 1 ist fehlerhaftPaketoperationen brauchen 1-Zugriff. führe 2 aus und versuche es erneut oder verwende --route treePaketoperationen brauchen 1; installiere es oder verwende --route treeDas von der Paketverwaltung verwaltete Journal-Startprogramm ist nicht verfügbarpaketzugehöriger Starter 1 ist nicht verfügbarPaketabfrage lieferte einen nicht unterstützten ZustandDie Paketabfrage meldete das Fehlen des Pakets in einem ungültigen FormatPaketabfrage lieferte eine fehlerhafte IdentitätPaketabfrage lieferte eine fehlerhafte AusgabePaketbeleg für 1 stimmt nicht mit dieser Hostroute übereinPaketbeleg für 1 ist fehlerhaftPaketbeleg für 1 wird von der Paketdatenbank nicht bestätigtPaketbeleg ist keine lesbare reguläre DateiPaket 1 bleibt installiertdie Paketinstallation erfordert 1; installiere es oder verwende --route treePaketzustand für 1 hat keinen Zugehörigkeitsbelegprüfe den Paketzustand von 1 mit 2Das Nutzdatenverzeichnis für 1 gehört nicht zur InstallationPlattformkatalogPlattformsignaturVorschau abgeschlossen; keine Änderungen vorgenommen.Vorschau abgeschlossen; keine Änderungen vorgenommenDer Ursprung des Produktions-Installationsprogramms muss 1 seinÖffentlicher Pfad 1 existiert, ist aber kein plattformverwalteter symbolischer LinkDer öffentliche Link für 1 stimmt nicht mit dem Beleg überein1; die Wiederherstellung ist unvollständig; bewahre die Nutzdaten und die Belege zur Prüfung aufIn der Weiterleitungsantwort von 1 fehlt der Location-HeaderÄnderung von Schema oder Authority bei einer Weiterleitung verbotenersetze 1 und 2 durch den 3-Anmeldenamen und die Adresse dieses Computers und lass das Terminal offen. der zweite Port lässt einen Agenten auf diesem Computer die Verbindung vom Browser deines anderen Computers aus abschließen.ersetze 1 und 2 durch den 3-Anmeldenamen und die Adresse dieses Computers. lass das Terminal offen und öffne dann 45 auf dem anderen Computer. der zweite Port lässt einen Agenten auf diesem Computer die Verbindung von diesem Browser aus abschließen.1: die Antwort überschreitet 2 Bytes1 ist erforderlich, um die Paketzugehörigkeit zu erkennen.FühreFühreführe das Installationsprogramm als die Person aus, die solstone nutzen wird, oder übergib 1 und richte die Dienste als diese Person einführe denselben 1-Befehl erneut aus.diesen Paketbefehl ausführen? antworte mit 1 oder 2Schema-1-Manifest darf 1 nicht enthaltenSchema-2-Manifest ohne 1Schema-2-Manifestversion muss gleich components.journal.version seinWähle 1-3 oder drücke 1 nur für die Journal-App: Wähle Komponenten nach Nummer (1-3) oder drücke 1 nur für das Journal: Wähle Komponenten nach Nummer (1-4) oder drücke 1 nur für das Journal: ausgewählte Binärdatei ist für das Entfernen des Dienstes 1 nicht verfügbarAusgewählte Komponenten erfolgreich deinstalliertAusgewählte Mac-Apps erfolgreich installiert. Öffne sie, um die Ersteinrichtung abzuschließen und Aktualisierungen zu erhalten.der Vorgang für den Dienst 1 ist fehlgeschlagen. beachte die Diagnosemeldungen obenDer Dienst für 1 konnte nicht entfernt werdenEinrichtung und Start des Dienstes wurden übersprungen (1).1-Abweichung für 2 (erwartet 3, erhalten 4)
solstone für Linux:

solstone für den Mac:
solstone für tmux konnte nicht in die solstone-App verschoben werden; es blieb an seinem Platzsolstone für tmux wurde noch nicht verschoben; führe die Aktualisierung später noch einmal aussolstone für tmux wurde behalten; das Verschieben wurde nicht genehmigtsolstone für tmux wurde in die solstone-App verschoben, aber die alte Installation konnte nicht entfernt werdensolstone für tmux wurde nicht verschoben: eine Einstellung, die es braucht, konnte nicht gespeichert werdensolstone für tmux wurde nicht in die solstone-App verschoben. um es zu verschieben, führe dieses Installationsprogramm unter deinem eigenen Konto aus, nicht als root.solstone für tmux wurde nicht in die solstone-App verschoben: das Verschieben ist auf diesem Computer noch nicht verfügbar.solstone für tmux wurde nicht in die solstone-App verschoben: 12 konnte nicht angelegt werdensolstone auf macOS erfordert Apple Siliconsolstone-Plattformkatalog:
solstone erfordert macOS 15 oder neuer1-Authentifizierung ist nicht gelungendas Terminal ist Teil der solstone-App. wähle desktopder Testmechanismus hat die Aktualisierung des globalen Paketbelegs absichtlich fehlschlagen lassenDiese Option gilt nur für Linux-Installationender Browser konnte nicht geöffnet werden. öffne den Link zur Ersteinrichtung oben.der Browser konnte nicht geöffnet werden. führe den Befehl oben aus.die Desktop-App ist für 1 nicht verfügbarDie heruntergeladene 1 hat eine ungültige CodesignaturDie heruntergeladene 1 hat eine falsche Bundle-IDDie heruntergeladene 1 hat ein falsches SignaturteamDie Signaturidentität der heruntergeladenen 1 konnte nicht gelesen werdenDas heruntergeladene 1-Disk-Image hat eine ungültige SignaturDie vom Paket 1 installierten Dateien stimmen nicht mit denen des signierten Releases überein.Die installierte 1 hat eine ungültige CodesignaturDie installierte 1 hat eine falsche Bundle-IDDie installierte 1 hat ein falsches SignaturteamDie Signaturidentität der installierten 1 konnte nicht gelesen werdendas Journal in 1 konnte nicht identifiziert werden, daher hat dieses Installationsprogramm es nicht übernommen: 2. Nichts wurde geändert. Für Hilfe siehe 3das Journal in 1 folgt dem 2-Kanal. Um es dort zu behalten, führe denselben Befehl erneut mit 3 4 aus. Nichts wurde geändert.das Journal in 1 ist als 2 installiert. Um es zu aktualisieren, führe denselben Befehl erneut mit 3 4 aus. Nichts wurde geändert.das Journal in 1 wurde vom eigenen Installationsprogramm des Journals installiert. Um es mit diesem Installationsprogramm zu entfernen, führe dieses Installationsprogramm zuerst mit 2 aus, wodurch das Journal dort übernommen wird, wo es ist, und entferne es dann. Nichts wurde geändert.1. Das Journal wurde installiert und ist einsatzbereit. Das Installationsprogramm konnte die Installation jedoch nicht vermerken. Sobald das oben genannte Problem behoben ist, führe denselben 2-Befehl erneut aus, um die Installation zu vermerken.Das Journal-Installationsprogramm hat die vorhandenen Dateien nicht überprüft.Das Journal ist installiert, aber die Installation seines Modells wurde nicht abgeschlossen. Nichts in deinem Journal wurde entfernt. Um sie abzuschließen, führe aus: 1 2, dann 31. Das Journal wurde nicht installiert. 2 denselben 3-Befehl erneut aus.Das Mac-App-Installationsprogramm entfernt keine AppsDas Mac-App-Installationsprogramm verwendet den aktuellen Release-KanalDie Mac-Apps aktualisieren sich selbst; öffne jede App, um sie zu aktualisierenDie Mac-Download-Weiterleitung ist fehlerhaftDer Mac-Download wurde außerhalb seines freigegebenen Release-Kanals weitergeleitetDie Paketdatenbank führt für das Paket 1 etwas anderes als eine Datei auf: 2.1das Paket 2 stimmt nicht mit dem signierten Release überein.Das Paket 1 auf diesem Computer ist für 2, und dieses Release ist für 3.Das Paket 1 auf diesem Computer, 2, ist neuer als dieses Release.Das Paket 1 auf diesem Computer ist nicht vollständig installiert. Prüfe es zuerst mit 2.das Paket 1 auf diesem Computer wird jetzt mit diesem Installationsprogramm aktualisiert.die solstone-App kann auf diesem Computer noch nicht starten, weil sie Bibliotheken braucht, die nicht installiert sind1. installiere sie mit 2 und führe dann denselben Befehl erneut aus.die solstone-App konnte solstone für tmux nicht übernehmen: 1die solstone-App konnte solstone für tmux nicht übernehmen (Exit 1)die Version, die es auswählt, stimmt nicht mit ihrem Installationsbeleg übereindie Version, die es auswählt, stimmt nicht mit ihrem Release-Datensatz übereindie Version, die es auswählt, hat einen ungültigen Digest-Datensatzdie Version, die es auswählt, hat keinen 1-Datensatzdie Version, die es auswählt, ist kein echtes Verzeichnisöffne dann solstone über dein App-Menü: der Journal-Tab dort findet dein Journal, und ein Klick stellt die Verbindung her.führe dann 1 2 auf diesem Computer aus, um einen Link auszugeben. öffne diesen Link innerhalb einer Minute auf dem anderen Computer.dieser Computer hat eine zweite Journal-Installation in 1, vom eigenen Installationsprogramm des Journals, daher ändert dieses Installationsprogramm keine von beiden. Nichts wurde geändert. Für Hilfe siehe 21; dieses Installationsprogramm konnte seinen Installationsbeleg nicht unter 2 zurücklegen1 Dieses Installationsprogramm hat es nicht übernommen. Nichts wurde geändert.1. Dieses Installationsprogramm hat dein Journal nicht übernommen. Dein Journal funktioniert unter 2 wie zuvor. 3 denselben 4-Befehl aus, um es erneut zu versuchen.dabei wird die solstone-App installiert, solstone für tmux in die App verschoben und solstone für tmux entfernt. was noch auf die Übertragung wartet, gelangt über die solstone-App in dein Journal. was nicht übertragen werden kann, bleibt auf diesem Computer.dabei wird solstone für tmux in die solstone-App verschoben und solstone für tmux entfernt. was noch auf die Übertragung wartet, gelangt über die solstone-App in dein Journal. was nicht übertragen werden kann, bleibt auf diesem Computer. wenn die solstone-App noch nicht gekoppelt ist, koppelt sie sich mit dem Journal, das solstone für tmux nutzt.Dieses Release kann das installierte Journal-Programm nicht überprüfen. Um die aktuelle Installation zu überprüfen, verwende das Journal-Installationsprogramm von 1 mit dem installierten Präfix, der Rolle und der Journal-Version aus seinem Installationsbeleg.Dieses Release hat kein Dateiinventar für das Paket 1.Das Dateiinventar dieses Releases für das Paket 1 ist nicht verwendbar.Der Digest des tmux-Artefakts ist ungültigIn einem tmux-Artefakteintrag fehlt 1Das Array der tmux-Artefakte ist ungültigtmux-PrüfsummenmanifestDas tmux-Prüfsummenmanifest ist ungültig (1)Im tmux-Prüfsummenmanifest fehlt 1tmux-PrüfsummensignaturDer Digest der tmux-Programmdatei ist ungültigDie Identität der tmux-Programmdatei stimmt nicht mit dem ausgewählten Plattformeintrag übereinDie native Identität von tmux stimmt nicht mit dem ausgewählten Plattformeintrag übereinDer Digest des ausgewählten tmux-Artefakts stimmt nicht mit den signierten Prüfsummen übereinDer ausgewählte tmux-Dateiname stimmt nicht mit seiner Erzeuger-Route übereinDie ausgewählte tmux-Route ist ungültig  - tmux: tmux-Integration von solstone (Rolle: tmux, Version: 1)
Der Quell-Commit von tmux ist ungültigDas tmux-Zielartefakt stimmt nicht mit dem ausgewählten Plattformeintrag übereintmux-ZielmanifestDas tmux-Zielmanifest enthält doppelte ausgewählte ArtefakteDer Digest des tmux-Zielmanifests stimmt nicht mit den signierten Prüfsummen übereinDas tmux-Zielmanifest ist ungültig (1)Im tmux-Zielmanifest fehlt 1Im tmux-Zielmanifest fehlt das ausgewählte ArtefaktDer Wert von 1 im tmux-Zielmanifest wird nicht unterstütztum die solstone-App auf diesem Computer hinzuzufügen, führe aus:um die Ersteinrichtung abzuschließen, öffne die Adresse deines Journals mit 1 am Ende, gewöhnlich 2.um Aktualisierungen über den Updater deines Systems zu erhalten, füge das solstone-Repository hinzu: 1Das Belegverzeichnis 1 für die Installation im Verzeichnisbaum ist nicht beschreibbarDer Beleg für die Installation von 1 im Verzeichnisbaum enthält einen unsicheren Pfad einer ProgrammdateiDer Beleg für die Installation von 1 im Verzeichnisbaum enthält ein unsicheres ZielDer Beleg für die Installation von 1 im Verzeichnisbaum stimmt nicht mit dem installierten Zustand übereinder Beleg für die Installation von 1 im Verzeichnisbaum hat eine ungültige DienstrichtlinieDer Beleg für die Installation von 1 im Verzeichnisbaum ist unvollständigim Beleg für die Installation von 1 im Verzeichnisbaum fehlt die DienstrichtlinieDer Beleg für die tree-Installation von 1 verweist auf Pfade außerhalb des verwalteten BereichsDer Belegpfad für die Installation im Verzeichnisbaum verweist auf keine lesbare reguläre DateiDer Belegpfad 1 für die Installation im Verzeichnisbaum verweist auf keine reguläre DateiDer Zustand des Verzeichnisbaums für 1 hat sich vor der Installation geändertDer Zustand des Verzeichnisbaums für 1 hat keinen ZugehörigkeitsbelegDer Zustand des Verzeichnisbaums für 1 ist unvollständigunkonfiguriertes Paket 1 stimmt nicht mit der ausstehenden Installation übereindas unkonfigurierte Paket 1 hat keine passende ausstehende Installation. prüfe den Zustand mit 2Deinstallation abgeschlossen.Deinstallations-Handler für 1 ist fehlgeschlagenDeinstallations-Handler für 1 fehltUnbekanntes Argument: 1Unbekannte Route: 1Nicht erkannte Komponente: 1Nicht erkannte Mac-Komponente: 1Nicht unterstützte Architektur für die solstone-App: 1Nicht unterstützte Architektur für tmux: 1nicht unterstützter Wert für 1: 2Nicht unterstütztes URL-Schema: 1Upgrade abgeschlossen.URL enthält ein verbotenes Fragment: 1URL enthält verbotene Userinfo: 1um die Apps in dieser Shell zu nutzen: 1Variante 1 für 2 auf 3 fehlt im ManifestÜberprüfe die Journal-Installation, bevor du sie entfernst.wurde gefundenwurde nicht gefunden1 wurde nicht an den vorgesehenen Ort verschobenohne den Datensatz dieses Installationsprogramms, daher ändert dieses Installationsprogramm es nicht. Nichts wurde geändert.dein Journal und die solstone-App aktualisieren sich selbst. einmal am Tag suchen sie nach einer neuen Version und installieren sie im Hintergrund. dein Journal startet nie von selbst neu. die neue Version läuft beim nächsten Start deines Journals. so schaltest du das aus: 1dein Journal wird jetzt mit diesem Installationsprogramm an seinem bisherigen Ort aktualisiert: 1dein Journal aktualisiert sich selbst. einmal am Tag sucht es nach einer neuen Version und installiert sie im Hintergrund. die neue Version läuft beim nächsten Start deines Journals. so schaltest du das aus: 11. Dein Journal wurde dort aktualisiert, wo es ist, in 2, aber dieses Installationsprogramm hat es nicht übernommen. Sobald das Problem oben behoben ist, führe denselben 3-Befehl erneut aus.deine Paketverwaltung
SOLSTONE_PACK_de
}
_sol_load_it() {
    _sol_pack_load <<'SOLSTONE_PACK_it'
  1) tutto ciò che è disponibile (journal, desktop)
  1) tutto ciò che è disponibile (journal, desktop, tmux)
  1) app del diario e app di solstone
  2) solo l'app del diario
  2) solo journal
  3) solo desktop
  3) solo l'app di solstone
  3) solo l'app di solstone (include il terminale, con o senza un desktop)
  4) solo tmux
serve una directory home per eseguire il programma di installazioneUn diario è già installato 1 Per aiuto, vedi 2Un diario è già installato da un pacchetto 1 o 2 3 Per disinstallarlo con questo programma di installazione, eseguilo prima con 4 per registrare l'installazione. Poi esegui la disinstallazione.Un diario è già installato da un pacchetto 1 o 2 3 Per aggiornarlo con questo programma di installazione, eseguilo invece con 4.Un diario è già installato in 1 2Un diario è già installato in 1 2 Per completare o aggiornare l'installazione di quel diario, esegui 3anche su questo computer è installato un pacchetto del diariodopo la configurazione, apri 12 e scegli "abbina un dispositivo" per creare il suo link di abbinamento.dopo la configurazione, esegui 1 2 e scegli "abbina un dispositivo" per creare il suo link di abbinamento.dopo la configurazione, esegui 1 2 su questo computer, apri il link sull'altro computer entro un minuto e scegli "abbina un dispositivo" per creare il suo link di abbinamento.Tutti i componenti selezionati sono stati installati correttamenteè stata lasciata una ricevuta di pacchetto vuota in 1
un'installazione esistente del diario usa il bootstrap di basso livello del diario; aggiornala con 1 21 2, e 3. Non è stato modificato nulla. Per correggere: 4, poi esegui di nuovo il programma di installazione.Un'altra installazione della piattaforma tiene bloccata la directory di installazione in 11 è comparso durante l'installazione; non è stato sostituito nullaL'architettura 1 non è supportata dalla piattaforma solstoneComponenti mac disponibili: app del diario, app di solstoneLa versione del contratto di bootstrap 1 non è supportata (richiede >= 2)La revisione del bootstrap 1 non è supportata (richiede >= 2)1 non può essere combinato con 2 o 31 non può contenere caratteri di controlloNon è possibile installare journal e cli insieme (origine ambigua)scegli cosa installare con 1 2, 3, 4, 5 o 6. ad esempio: 7scegli cosa installare con 1 2, 3, 4 o 5. ad esempio: 6scegli 1 o 2Il componente 1 risulta gestito sia dalla modalità ad albero sia da quella a pacchettoIl componente 1 non è installato; l'aggiornamento non installa niente di nuovoIl componente 1 è gestito dal gestore dei pacchettiIl componente 1 è gestito dall'installazione nell'albero delle directory1 contiene una sintassi di shell o di percorso non supportataNon è stato possibile aggiornare in modo atomico il link alla versione corrente di 1Non è stato possibile pubblicare in modo atomico il link all'eseguibile 1Non è stato possibile pubblicare in modo atomico la ricevuta di installazione dell'alberoNon è stato possibile creare una directory di preparazione protetta in 1Non è stato possibile creare la destinazione del componente 1Non è stato possibile creare la directory pubblica dei binari 1Non è stato possibile creare lo spazio di lavoro del programma di installazioneNon è stato possibile creare la directory della ricevuta dell'albero 1Non è stato possibile espellere l'immagine disco verificata di 1Non è stato possibile scartare la ricevuta vuota di disinstallazione dell'alberoNon è stato possibile scaricare e verificare 1. Controlla la connessione o 2, poi riprova.non è stato possibile scaricare da 1; controlla eventuali errori sopra e riprovaNon è stato possibile estrarre 1 nella sua destinazione indirizzata per contenutoNon è stato possibile estrarre l'archivio 1 verificato.Non è stato possibile installare 1 in 2Non è stato possibile conservare una copia della ricevuta di installazione prima di prendere in carico il diario. Non è stato modificato nulla.Non è stato possibile rendere eseguibile 1Non è stato possibile rendere eseguibile il gestore di installazione di 1Non è stato possibile rendere eseguibile il gestore di disinstallazione di 1Non è stato possibile montare l'immagine disco 1 scaricataNon è stato possibile preparare un punto di montaggio per 1non è stato possibile preparare il runtime del programma di installazioneNon è stato possibile conservare la sezione della ricevuta del pacchettonon è stato possibile conservare la sezione della ricevuta del pacchetto per 1Non è stato possibile conservare la sezione della ricevuta del pacchetto per 1Non è stato possibile conservare la sezione della ricevuta 1Non è stato possibile conservare la sezione invariata della ricevuta 1Non è stato possibile proteggere lo spazio di lavoro del programma di installazioneNon è stato possibile pubblicare la ricevuta del pacchettoNon è stato possibile pubblicare la ricevuta di disinstallazione del pacchettonon è stato possibile pubblicare la ricevuta aggiornata del pacchettoNon è stato possibile pubblicare l'intestazione della ricevuta del pacchettoNon è stato possibile pubblicare l'intestazione della ricevuta dell'alberoNon è stato possibile pubblicare la ricevuta di disinstallazione dell'alberoNon è stato possibile interrogare il pacchetto 1Non è stato possibile interrogare l'identità del pacchetto per 1Non è stato possibile leggere 1Non è stato possibile leggere l'identità del pacchetto per 1Non è stato possibile leggere la ricevuta del pacchettoNon è stato possibile leggere i file installati dal pacchetto 1.Non è stato possibile registrare che il link 1 è assenteNon è stato possibile annotare il percorso esistente 1Non è stato possibile annotare il puntatore esistente 1non è stato possibile annotare lo stato di 1Non è stato possibile annotare l'installazione del diario in sospesoNon è stato possibile rimuovere la ricevuta dell'albero completata1. non è stato possibile rimuovere i file di installazione incompleti in 2Non è stato possibile rimuovere i puntatori di proprietà del diarioNon è stato possibile rimuovere le versioni installate del software del diarionon è stato possibile rimuovere il pacchetto 1; controlla l'eventuale output sopraNon è stato possibile rimuovere il link alla versione corrente di 1Non è stato possibile rimuovere le righe 1 del diario dai file di avvio della tua shellNon è stato possibile rimuovere i file di installazione di 1Non è stato possibile rimuovere il link all'eseguibile di 1Non è stato possibile conservare lo stato della ricevuta del pacchettonon è stato possibile conservare lo stato della ricevuta del pacchettoNon è stato possibile preparare il puntatore corrente di 1non è stato possibile preparare lo stato di ripristino del gestoreNon è stato possibile preparare 1 in 2non è stato possibile preparare il runtime del programma di installazioneNon è stato possibile preparare la ricevuta del componente del pacchettoNon è stato possibile preparare la ricevuta del pacchettoNon è stato possibile preparare il file temporaneo per leggere la ricevuta del pacchettoNon è stato possibile preparare lo stato di ripristino del puntatoreNon è stato possibile preparare il puntatore pubblico di 1non è stato possibile preparare la ricevuta aggiornata del pacchettonon è stato possibile preparare il ripristino del servizio per 1non è stato possibile preparare lo stato di ripristino del servizioNon è stato possibile preparare l'intestazione della ricevuta del pacchettoNon è stato possibile preparare la ricevuta del diario in sospesoNon è stato possibile preparare la sezione della ricevuta 1Non è stato possibile preparare la ricevuta di installazione dell'alberoNon è stato possibile preparare l'intestazione della ricevuta dell'alberoNon è stato possibile preparare la ricevuta di disinstallazione dell'alberoNon è stato possibile verificare i file 1 installati rispetto alla versione firmata. Installa una versione più recente.non è stato possibile scrivere il runtime del programma di installazioneNon è stato possibile verificare crittograficamente 11 serve per installare le app per macIl percorso corrente di 1 esiste ma non è un collegamento simbolico gestito dalla piattaformaIl link alla versione corrente di 1 non corrisponde alla relativa ricevutaL'hash dell'artefatto desktop non è validoNell'elemento dell'artefatto desktop manca 1L'array degli artefatti desktop non è validoL'hash di Cargo.lock per desktop non è validoL'artefatto nativo desktop non coincide con la voce di piattaforma selezionataL'identità nativa desktop non coincide con la voce di piattaforma selezionatamanifest nativo desktopIl manifest nativo desktop contiene artefatti selezionati duplicatiIl manifest nativo desktop non è valido (1)Al manifest nativo desktop manca 1Al manifest nativo desktop manca l'artefatto selezionatoIl manifest nativo desktop 1 non è supportatofirma nativa desktopIl nome del file selezionato per desktop non corrisponde alla modalità con cui è stato prodottoLa via desktop selezionata non è valida  - desktop: solstone Desktop (ruolo: desktop, versione: 1)
Il commit di origine desktop non è validoimmagine disco di 1solstone si aggiorna solo in avanti (1 è precedente a 2). non è stato modificato nulla. se hai passato 3, esegui di nuovo il programma di installazione senza quella opzione per installare l'ultima versione.scaricamentoscaricamento di 1 non riuscito; controlla eventuali errori sopra e riprovascaricamento di 1 in corso1 serve per confrontare le versioni dei pacchetti Debian1 serve per rilevare se l'installazione è gestita dal gestore dei pacchettiL'eseguibile di 1 non coincide con la sua ricevutaL'eseguibile di 1 non risulta associato all'installazioneEseguibile 1 non trovato nell'albero di directory estrattoAtteso un bundle dell'applicazione in 1Non è stato possibile scaricare 1Serve una radice fittizia del pacchetto per la configurazione del diario1 dal pacchetto 2 non corrisponde alla versione firmata.finisci la configurazione: 1 2finisci la configurazione: 12finisci la configurazione nel browser che si è appena aperto. se lo chiudi, esegui: 1 2da un altro computer, inoltra le porte del diario tramite 1:1 del pacchetto 2 manca oppure non è un file regolare.non è stato possibile installare il pacchetto 1; controlla l'eventuale output sopraLo schema 1 è consentito solo per host di loopback: 2stato 1 2 da 3stato 1 2 durante lo scaricamento di 3host 1 non approvato: 2Errore iniettato prima della pubblicazione del puntatore correnteInterruzione iniettata della disinstallazione dell'alberoinstallazione completata.directory di installazione: 1Il gestore di installazione per 1 ha restituito un erroreManca il gestore di installazione per 1La ricevuta di installazione di 1 ha il ruolo sbagliatoIl formato della ricevuta di installazione di 1 non è validoLa ricevuta di installazione contiene più voci di assegnazione per 1La ricevuta di installazione non è un file regolare leggibileinstallazione interrotta; nessuna app esistente è stata sostituitainstallazione interrotta; conserva i file installati e le ricevute prima di riprovarel'installazione è stata interrottaCi sono file installati senza una ricevuta che indichi da quale installazione dipendonoIl pacchetto journal installato è registrato con il ruolo 1Per il pacchetto installato 1 manca una ricevuta univocaIl pacchetto installato 1 non coincide con la ricevuta previstaIl pacchetto installato 1 non coincide con la ricevuta del payloadIl pacchetto installato 1 ha una fase della ricevuta non validaIl pacchetto installato 1 non ha una ricevuta di proprietàIl pacchetto installato 1 ha un'architettura imprevista 2L'identità del pacchetto installato non coincide con il candidato 1La versione 2 del pacchetto installato 1 è più recente del candidato 3manca una ricevuta di piattaforma per l'installazione di 1. conserva i file installati. non è possibile stabilire se li gestisce la piattaformanon è stato possibile confermare, per questo aggiornamento, il verificatore degli aggiornamenti 1 installatoSelezione di componenti non valida '1'Selezione di componenti non valida '1' (per saltare il menu, esegui: 2; scelte: 3)Origine del programma di installazione non valida: 1Origine di loopback non valida: 1Versione della piattaforma non valida: 1Canale di release non valido: 11 è già installato. gli aggiornamenti si fanno dall'app stessa.1 non è una directory delle applicazioni disponibile'1' non è tra le scelte.
1 non è scrivibile; scarica l'app e spostala lì con 2serve perché due installazioni non possano eseguirsi insiemeserve per controllare ogni scaricamentoserve per estrarre i file da ogni downloadnon è stato installato da 1il suo puntatore corrente non è leggibileil link alla versione corrente punta fuori dal suo albero di directoryla sua ricevuta di installazione non annota la verifica della firmala sua ricevuta di installazione ha uno schema non supportatola ricevuta di installazione non contiene esattamente un campo 1la sua ricevuta di installazione non è un file leggibilela sua ricevuta di installazione non è per un'installazione ad alberola sua ricevuta di installazione è troppo grandela sua ricevuta di installazione annota una versione non validala sua ricevuta di installazione annota un ruolo o uno stato di configurazione non supportatola sua ricevuta di installazione non annota nessun canale di releaseil suo comando journal non riporta la versione nella ricevuta di installazionemanca il suo comando journalmanca la sua directory di versione o il suo puntatore correntesidecar della somma di controllo del diarioIl sidecar della somma di controllo del diario non coincide con la voce di piattaforma selezionataIl sidecar della somma di controllo del diario non è valido (1)Al sidecar della somma di controllo del diario manca il file richiesto 1non è stato possibile completare la disinstallazione pulita del diarioil comando del diario non corrisponde all'albero di directory della sua installazioneil link alla versione corrente del diario non risulta associato all'installazioneil puntatore corrente del diario non è leggibileil link alla versione corrente del diario punta fuori dal suo albero di installazionemanca la destinazione del link alla versione corrente del diariola ricevuta di installazione del diario non coincide con lo stato installatol'installazione del diario non è stata completata. vedi l'output qui soprail programma di avvio del diario non coincide con lo stato installatola versione del programma di avvio del diario non coincide con la sua ricevutaLa revisione minima del bootstrap del diario non è validaLa mappa dei file nativi del diario non coincide con la voce di piattaforma selezionataL'identità nativa del diario non coincide con la voce di piattaforma selezionatamanifest nativo del diarioIl manifest nativo del diario non è valido (1)Al manifest nativo del diario manca 1Al manifest nativo del diario manca il file richiesto 1firma nativa del diarioil payload del diario contiene un collegamento simbolico non supportatoIl commit di release del diario non è validoIl campo di release del diario 1 non coincide con la voce di piattaforma selezionataL'identità di release del diario non coincide con la voce di piattaforma selezionataL'hash del lock di release del diario non è validometadati di release del diarioI metadati di release del diario non sono validi (1)Il nome del file selezionato per journal non corrisponde alla modalità con cui è stato prodottoLa via del diario selezionata non è validaLa configurazione iniziale del diario non è stata completata. Vedi l'output qui sopra. Dopo aver risolto il problema, esegui di nuovo lo stesso comando 1. Se l'installazione del modello è rimasta incompleta, esegui prima 2 3.  - journal: solstone Journal (ruolo: journal/cli, versione: 1)
il tuo diario si aprirà nel browser. per installare le librerie desktop necessarie per aprirlo in una finestra propria, esegui 1.il tuo diario si aprirà nel browser. per usare la finestra del diario su questo computer, installa il pacchetto di sistema desktop di solstone con il suo profilo AppArmor.L'ultima versione della piattaforma non è validaLa risposta che indica l'ultima versione ha un formato non validomacos non ha accettato l'app 1 scaricatamacos non ha accettato l'immagine disco 1 scaricatamacos non ha accettato l'app 1 installatanon è stato possibile determinare la versione di macosla versione di macos 1 non è supportatala coordinata di catalogo del manifest non coincide con la coordinata richiestail campo 1 del manifest supera il numero massimo di cifreil campo 1 del manifest non è validoIl manifest contiene chiavi duplicate (1)Al manifest manca il campo richiesto 1Il canale del manifest non coincide con il canale richiestoIl canale del manifest non è validoLa revisione minima del programma di installazione nel manifest non è validaL'ID della chiave di piattaforma del manifest non coincide con il pin incorporatoL'ID della chiave di piattaforma del manifest non è validola versione di piattaforma del manifest non coincide con la coordinata richiestala versione di piattaforma del manifest non è validala versione del protocollo del manifest deve essere 1Manifest rifiutato dal parser della whitelist dello schema RFC 8785 (1)Il manifest richiede la revisione minima del programma di installazione 1 (questo programma di installazione è alla revisione 2)1 non è più disponibile durante la verifica. Esegui di nuovo il programma di installazione.spostare solstone per tmux nell'app di solstone? rispondi 1 o 2: Reindirizzamento a più salti o codice diverso da 200 (1) da 2L'autorità nativa 1 '2' non coincide con il pin atteso '3:4' per il componente desktopL'autorità nativa 1 '2' non coincide con il pin atteso '3' per il componente 41 richiede un valore1 richiede un valore; vedi 21 richiede il percorso assoluto di una directoryPer 1 2 serve 3, che non è stato trovato. Non è stato modificato nulla. Ometti 4 per usare la modalità predefinita di installazione nell'albero delle directory.Népoi apri solstone dal menu delle app. la scheda del diario trova un diario su questo computer o accetta un link di abbinamento da un diario su un altro computer.Non hai selezionato alcun componenteNon hai selezionato alcun componente (per saltare il menu, esegui: 1. Opzioni: 2)Nessun componente installato rilevato per l'aggiornamento1 2 né 31. Non è stato rimosso nulla dal tuo diario. 2 di nuovo lo stesso comando 3 per completare l'installazione del diario.Avviso: 1Avviso: 1 è stato installato, ma la sua immagine disco è ancora montata.su questo computer l'app di solstone non prende nulla dallo schermo, dall'audio o dall'attività sul desktop finché non attivi queste fonti nell'app.Quando il problema qui sopra è risolto, eseguiquando il problema qui sopra è risolto, eseguiuno dei due serve per scaricare solstoneIl sistema operativo 1 non è supportato da solstoneoppure apri solstone dal menu delle app: la scheda del diario trova il tuo diario e basta un clic per connetterti.Origine non approvata: 1il comando del pacchetto richiede un'approvazione prima di poter essere eseguitoil piano del comando del pacchetto non era utilizzabileil comando del pacchetto non è stato approvatoIl database dei pacchetti non conferma la ricevuta del payload per 1L'identità nel database dei pacchetti per 1 non coincide con la sua ricevutaL'helper dei pacchetti non è riuscito a preparare l'operazione per 1Non è stato possibile eseguire il PING dell'helper dei pacchettiLo script dell'helper dei pacchetti non è stato trovato in 1L'identità del pacchetto per 1 è malformatale operazioni sui pacchetti richiedono l'accesso 1; esegui 2, poi riprova, oppure usa la via ad alberole operazioni sui pacchetti richiedono 1; installalo o usa la via ad alberoIl programma di avvio del diario gestito dal pacchetto non è disponibileil programma di avvio 1 gestito dal pacchetto non è disponibileL'interrogazione del pacchetto ha restituito uno stato non supportatoLa query ha segnalato che il pacchetto è assente, ma la risposta ha un formato non validoL'interrogazione del pacchetto ha restituito un'identità malformataL'interrogazione del pacchetto ha restituito un output malformatoLa ricevuta del pacchetto per 1 non coincide con la via di questo hostLa ricevuta del pacchetto per 1 ha un formato non validoLa ricevuta del pacchetto per 1 non è confermata dal database dei pacchettiLa ricevuta del pacchetto non è un file regolare leggibileIl pacchetto 1 resta installatola via a pacchetto richiede 1; installalo o usa la via ad alberoLo stato del pacchetto per 1 non ha una ricevuta di proprietàlo stato del pacchetto per 1 va ispezionato con 2La directory del payload per 1 non appartiene all'installazionecatalogo della piattaformafirma della piattaformaanteprima completata; nessuna modifica eseguita.anteprima completata; nessuna modifica eseguitaL'origine del programma di installazione di produzione deve essere 1Il percorso pubblico 1 esiste ma non è un collegamento simbolico gestito dalla piattaformaIl collegamento pubblico di 1 non corrisponde alla sua ricevuta1. il ripristino è incompleto. conserva il payload e le ricevute per poterli esaminareNella risposta di reindirizzamento da 1 manca l'intestazione LocationCambio di schema o di autorità nel reindirizzamento non consentitosostituisci 1 e 2 con il nome utente 3 e l'indirizzo di questo computer, e tieni aperto quel terminale. la seconda porta permette a un agente su questo computer di finire la connessione dal browser dell'altro computer.sostituisci 1 e 2 con il nome utente 3 e l'indirizzo di questo computer. tieni aperto quel terminale, poi apri 45 sull'altro computer. la seconda porta permette a un agente su questo computer di finire la connessione da quel browser.la risposta di 1 supera 2 byte1 serve per determinare a quale pacchetto appartengono i fileEseguieseguiesegui il programma di installazione come la persona che userà solstone, oppure passa 1 e configura i servizi come quella personaesegui di nuovo lo stesso comando 1.eseguire questo comando del pacchetto? rispondi 1 o 2il manifest schema 1 non deve contenere 1al manifest schema 2 manca 1la versione del manifest schema 2 deve essere uguale a components.journal.versionScegli 1-3, oppure premi 1 per la sola app del diario: Seleziona i componenti per numero (1-3) oppure premi 1 per il solo diario: Seleziona i componenti per numero (1-4) oppure premi 1 per il solo diario: il binario selezionato non è disponibile per la rimozione del servizio 1Componenti selezionati disinstallati correttamenteApp per mac selezionate installate correttamente. Apri ciascuna per finire la configurazione e ricevere gli aggiornamenti.non è stato possibile completare l'operazione del servizio 1; vedi la diagnostica qui sopraNon è stato possibile rimuovere il servizio per 1configurazione e avvio del servizio saltati (1).1 non coincide per 2 (atteso 3, ottenuto 4)
solstone per linux:

solstone per mac:
non è stato possibile spostare solstone per tmux nell'app di solstone; è stato lasciato dov'erasolstone per tmux non è ancora stato spostato; esegui di nuovo l'aggiornamento più tardisolstone per tmux è stato mantenuto; lo spostamento non è stato approvatosolstone per tmux è stato spostato nell'app di solstone, ma non è stato possibile rimuovere la vecchia installazionesolstone per tmux non è stato spostato: non è stato possibile salvare un'impostazione che gli servesolstone per tmux non è stato spostato nell'app di solstone. per spostarlo, esegui il programma di installazione con il tuo account, non come root.solstone per tmux non è stato spostato nell'app di solstone: lo spostamento non è ancora disponibile su questo computer.solstone per tmux non è stato spostato nell'app di solstone: non è stato possibile creare 12solstone su macos richiede Apple SiliconCatalogo della piattaforma solstone:
solstone richiede macos 15 o successivoAutenticazione con 1 non riuscitail terminale fa parte dell'app di solstone; scegli desktopil meccanismo di test ha provocato un errore nell'aggiornamento della ricevuta globale dei pacchettiQuell'opzione vale solo per le installazioni linuxnon è stato possibile aprire il browser. apri il link di configurazione qui sopra.non è stato possibile aprire il browser. esegui il comando qui sopra.l'app desktop non è disponibile per 1L'app 1 scaricata ha una firma del codice non validaL'app 1 scaricata ha un identificatore di bundle erratoL'app 1 scaricata ha un team di firma erratoNon è stato possibile leggere l'identità di firma dell'app 1 scaricataL'immagine disco 1 scaricata ha una firma non validaI file installati dal pacchetto 1 non corrispondono a quelli della versione firmata.L'app 1 installata ha una firma del codice non validaL'app 1 installata ha un identificatore di bundle erratoL'app 1 installata ha un team di firma erratoNon è stato possibile leggere l'identità di firma dell'app 1 installatanon è stato possibile identificare il diario in 1, quindi questo programma di installazione non l'ha preso in carico: 2. Non è stato modificato nulla. Per assistenza, vedi 3il diario in 1 segue il canale 2. Per mantenerlo su quel canale, esegui di nuovo lo stesso comando con 3 4. Non è stato modificato nulla.il diario in 1 è installato come 2. Per aggiornarlo, esegui di nuovo lo stesso comando con 3 4. Non è stato modificato nulla.il diario in 1 è stato installato dal suo programma di installazione. Per rimuoverlo con questo programma, eseguilo prima con 2 per prenderlo in carico dov'è, poi rimuovilo. Non è stato modificato nulla.1. Il diario è installato e pronto all'uso, ma questo programma di installazione non ha potuto registrare l'installazione. Una volta risolto il problema indicato sopra, esegui di nuovo lo stesso comando 2 per registrarla.Il programma di installazione del diario non ha verificato i file esistenti.Il diario è installato, ma l'installazione del suo modello non è terminata. Non è stato rimosso nulla dal tuo diario. Per completarla, esegui 1 2, poi 31. Il diario non è stato installato, quindi 2 di nuovo lo stesso comando 3.Il programma di installazione delle app per mac non rimuove le appIl programma di installazione delle app per mac usa il canale stabileLe app per mac si aggiornano da sole; apri ciascuna app per aggiornarlaIl reindirizzamento del download per mac ha un formato non validoLo scaricamento per mac è stato reindirizzato fuori dal suo canale di distribuzione approvatoIl database dei pacchetti elenca qualcosa che non è un file per il pacchetto 1: 2.1il pacchetto 2 non corrisponde alla versione firmata.Il pacchetto 1 su questo computer è per 2, e questa versione è per 3.Il pacchetto 1 su questo computer, 2, è più recente di questa versione.Il pacchetto 1 su questo computer non è installato del tutto. Controllalo prima con 2.il pacchetto 1 su questo computer ora si aggiorna con questo programma di installazione.l'app di solstone non può ancora avviarsi su questo computer, perché le servono librerie che non sono installate1. installale con 2 e poi esegui di nuovo lo stesso comando.l'app di solstone non è riuscita a prendere in carico solstone per tmux: 1l'app di solstone non è riuscita a prendere in carico solstone per tmux (codice di uscita 1)la versione che seleziona non coincide con la sua ricevuta di installazionela versione che seleziona non coincide con il suo registro di versionela versione che seleziona ha un registro dell'hash non validola versione che seleziona non ha un registro 1la versione che seleziona non è una directory realepoi apri solstone dal menu delle app: la scheda del diario trova il tuo diario e basta un clic per connetterti.poi esegui 1 2 su questo computer per mostrare un link. apri quel link sull'altro computer entro un minuto.su questo computer c'è una seconda installazione del diario in 1, fatta con il programma di installazione del diario. Questo programma di installazione le lascerà entrambe come sono. Non è stato modificato nulla. Per assistenza, vedi 21. questo programma di installazione non ha potuto ripristinare la sua ricevuta di installazione in 21 Questo programma di installazione non l'ha preso in carico. Non è stato modificato nulla.1. Questo programma di installazione non ha preso in carico il tuo diario, che funziona come prima, in 2. 3 lo stesso comando 4 per riprovare.questa operazione installa l'app di solstone, vi trasferisce solstone per tmux e rimuove solstone per tmux. il materiale ancora in attesa va nel tuo diario tramite l'app di solstone. quello che non può arrivare al diario resta su questo computer.questa operazione trasferisce solstone per tmux nell'app di solstone e rimuove solstone per tmux. il materiale ancora in attesa va nel tuo diario tramite l'app di solstone. quello che non può arrivare al diario resta su questo computer. se l'app di solstone non è ancora abbinata, si abbina con il diario usato da solstone per tmux.Questa versione non può verificare il programma del diario installato. Per verificare l'installazione attuale, usa il programma di installazione del diario da 1 con il prefisso, il ruolo e la versione del diario indicati nella ricevuta di installazione.Questa versione non ha un inventario dei file per il pacchetto 1.L'inventario dei file di questa versione per il pacchetto 1 non è utilizzabile.L'hash dell'artefatto tmux non è validoA una voce degli artefatti di tmux manca 1L'array degli artefatti tmux non è validomanifest della somma di controllo di tmuxIl manifest della somma di controllo di tmux non è valido (1)Al manifest della somma di controllo di tmux manca 1firma della somma di controllo di tmuxL'hash dell'eseguibile tmux non è validoL'identità dell'eseguibile tmux non coincide con la voce di piattaforma selezionataL'identità nativa di tmux non coincide con la voce di piattaforma selezionataL'hash dell'artefatto tmux selezionato non coincide con le somme di controllo firmateIl nome del file tmux selezionato non corrisponde a quello previsto per il metodo d'installazione del produttoreLa via tmux selezionata non è valida  - tmux: solstone Tmux Integration (ruolo: tmux, versione: 1)
Il commit di origine tmux non è validoL'artefatto di destinazione tmux non coincide con la voce di piattaforma selezionatamanifest di destinazione di tmuxIl manifest di destinazione tmux contiene artefatti selezionati duplicatiL'hash del manifest di destinazione tmux non coincide con le somme di controllo firmateIl manifest di destinazione tmux non è valido (1)Al manifest di destinazione tmux manca 1Al manifest di destinazione tmux manca l'artefatto selezionatoIl valore di 1 nel manifest di destinazione di tmux non è supportatoper aggiungere l'app di solstone su questo computer, esegui:per finire la configurazione, apri l'indirizzo del tuo diario con 1 alla fine, di solito 2.per ricevere gli aggiornamenti dall'aggiornatore del sistema, aggiungi il repository di solstone: 1La directory della ricevuta dell'albero 1 non è scrivibileLa ricevuta dell'albero per 1 contiene un percorso di eseguibile non sicuroLa ricevuta dell'albero per 1 contiene una destinazione non sicuraLa ricevuta dell'albero per 1 non coincide con lo stato installatola ricevuta dell'albero per 1 ha una policy del servizio non validaLa ricevuta dell'albero per 1 è incompletaalla ricevuta dell'albero per 1 manca la policy del servizioLa ricevuta dell'installazione ad albero per 1 indica percorsi esterni a quelli gestitiIl percorso della ricevuta dell'albero non è un file regolare leggibileIl percorso della ricevuta dell'albero 1 non è un file regolareLo stato dell'albero per 1 è cambiato prima dell'installazioneLo stato dell'albero per 1 non ha una ricevuta di proprietàLo stato dell'albero per 1 è incompletoil pacchetto non configurato 1 non coincide con l'installazione in sospesoil pacchetto non configurato 1 non ha un'installazione in sospeso corrispondente. controlla lo stato con 2disinstallazione completata.Non è stato possibile eseguire il gestore di disinstallazione per 1Manca il gestore di disinstallazione per 1Argomento sconosciuto: 1Via sconosciuta: 1Componente non riconosciuto: 1Componente mac non riconosciuto: 1Architettura non supportata per l'app desktop: 1Architettura non supportata per Tmux: 11 non supportato: 2Schema URL non supportato: 1aggiornamento completato.L'URL contiene un frammento non consentito: 1L'URL contiene userinfo non consentito: 1per usare le app in questa shell: 1La variante 1 per 2 su 3 manca nel manifestVerifica l'installazione del diario prima di rimuoverla.è stato trovatonon è stato trovatoNon è stato possibile spostare 1 nella posizione previstasenza il registro di questo programma di installazione, quindi questo programma di installazione non lo modificherà. Non è stato modificato nulla.il tuo diario e l'app di solstone si aggiornano da soli. una volta al giorno cercano una nuova versione e la installano in secondo piano. il tuo diario non si riavvia mai da solo. la nuova versione entra in uso al prossimo avvio del diario. per disattivare gli aggiornamenti automatici: 1da ora questo programma di installazione aggiorna il tuo diario nella posizione in cui si trova: 1il tuo diario si aggiorna da solo: una volta al giorno cerca una nuova versione e la installa in background. la nuova versione parte la prossima volta che il tuo diario si avvia. per disattivarlo: 11. Il tuo diario è stato aggiornato dov'è, in 2, ma questo programma di installazione non l'ha preso in carico. Quando il problema qui sopra è risolto, esegui di nuovo lo stesso comando 3.il tuo gestore di pacchetti
SOLSTONE_PACK_it
}
_sol_load_te() {
    _sol_pack_load <<'SOLSTONE_PACK_te'
  1) అందుబాటులో ఉన్నదంతా (journal, డెస్క్‌టాప్)
  1) అందుబాటులో ఉన్నదంతా (journal, డెస్క్‌టాప్, tmux)
  1) జర్నల్ యాప్ మరియు solstone యాప్
  2) జర్నల్ యాప్ మాత్రమే
  2) journal మాత్రమే
  3) డెస్క్‌టాప్ యాప్ మాత్రమే
  3) solstone యాప్ మాత్రమే
  3) solstone యాప్ మాత్రమే (టర్మినల్ చేర్చబడింది, డెస్క్‌టాప్ ఉన్నా లేకపోయినా)
  4) tmux మాత్రమే
ఇన్‌స్టాలర్‌ను నడపడానికి హోమ్ డైరెక్టరీ అవసరంజర్నల్ ఇప్పటికే ఇన్‌స్టాల్ అయి ఉంది 1 సహాయం కోసం, చూడండి: 2జర్నల్ ఇప్పటికే 1 లేదా 2 ప్యాకేజీ నుండి ఇన్‌స్టాల్ అయి ఉంది 3 ఈ ఇన్‌స్టాలర్‌తో దాన్ని తీసివేయడానికి, ముందు ఈ ఇన్‌స్టాలర్‌ను 4 తో నడపండి. అది దాన్ని నమోదు చేస్తుంది, తర్వాత దాన్ని తీసివేయండి.జర్నల్ ఇప్పటికే 1 లేదా 2 ప్యాకేజీ నుండి ఇన్‌స్టాల్ అయి ఉంది 3 ఈ ఇన్‌స్టాలర్‌తో దాన్ని అప్‌డేట్ చేయడానికి, బదులుగా 4 తో నడపండి.జర్నల్ ఇప్పటికే 1 లో ఇన్‌స్టాల్ అయి ఉంది 2జర్నల్ ఇప్పటికే 1 లో ఇన్‌స్టాల్ అయి ఉంది 2 ఆ జర్నల్‌ను పూర్తి చేయడానికి లేదా అప్‌డేట్ చేయడానికి, నడపండి: 3ఈ కంప్యూటర్‌లో జర్నల్ ప్యాకేజీ కూడా ఇన్‌స్టాల్ అయి ఉందిసెటప్ తర్వాత 12 తెరవండి. పెయిరింగ్ లింక్ సృష్టించడానికి "ఒక పరికరాన్ని పెయిరింగ్ చేయండి" ఎంచుకోండి.సెటప్ తర్వాత 1 2 నడపండి. పెయిరింగ్ లింక్ సృష్టించడానికి "ఒక పరికరాన్ని పెయిరింగ్ చేయండి" ఎంచుకోండి.సెటప్ తర్వాత ఈ కంప్యూటర్‌లో 1 2 నడపండి. ఒక నిమిషంలో మరో కంప్యూటర్‌లో లింక్ తెరిచి, పెయిరింగ్ లింక్ సృష్టించడానికి "ఒక పరికరాన్ని పెయిరింగ్ చేయండి" ఎంచుకోండి.ఎంచుకున్న కాంపోనెంట్‌లన్నీ విజయవంతంగా ఇన్‌స్టాల్ అయ్యాయిఖాళీ ప్యాకేజీ రిసీప్ట్ ఇక్కడ వదిలివేయబడింది: 1
ఉన్న జర్నల్ ఇన్‌స్టాల్ లో-లెవెల్ journal బూట్‌స్ట్రాప్ వాడుతుంది; దాన్ని 1 2 తో అప్‌డేట్ చేయండి1 2, మరియు 3. ఏమీ మార్చబడలేదు. సరిచేయడానికి: 4, తర్వాత ఇన్‌స్టాలర్‌ను మళ్ళీ నడపండి.మరో ప్లాట్‌ఫామ్ ఇన్‌స్టాలేషన్ వల్ల 1 వద్ద ట్రీ లాక్ అయింది1 ఇన్‌స్టాల్ సమయంలో కనబడింది; ఏదీ భర్తీ కాలేదుఆర్కిటెక్చర్ 1 కు solstone ప్లాట్‌ఫామ్ మద్దతు ఇవ్వదుఅందుబాటులో ఉన్న mac కాంపోనెంట్‌లు: జర్నల్ యాప్, solstone యాప్బూట్‌స్ట్రాప్ ఒప్పందం వెర్షన్ 1కు మద్దతు లేదు (>= 2 అవసరం)బూట్‌స్ట్రాప్ రివిజన్ 1 కు మద్దతు లేదు (>= 2 అవసరం)1 ను 2 లేదా 3 తో కలపలేం1 లో కంట్రోల్ అక్షరాలు ఉండకూడదుjournal మరియు cli రెండింటినీ ఒకేసారి ఇన్‌స్టాల్ చేయలేం (మూలం స్పష్టంగా లేదు)1 తో ఏమి ఇన్‌స్టాల్ చేయాలో ఎంచుకోండి: 2, 3, 4, 5, లేదా 6. ఉదాహరణకు: 71 తో ఏమి ఇన్‌స్టాల్ చేయాలో ఎంచుకోండి: 2, 3, 4, లేదా 5. ఉదాహరణకు: 61 లేదా 2 ఎంచుకోండికాంపోనెంట్ 1 ను ట్రీ మార్గం మరియు ప్యాకేజీ మార్గం రెండూ క్లెయిమ్ చేశాయికాంపోనెంట్ 1 ఇన్‌స్టాల్ అయి లేదు; అప్‌గ్రేడ్ కొత్తది ఏదీ ఇన్‌స్టాల్ చేయదుకాంపోనెంట్ 1 ప్యాకేజీ యాజమాన్యంలో ఉందికాంపోనెంట్ 1 ట్రీ యాజమాన్యంలో ఉంది1 లో మద్దతు లేని షెల్ లేదా పాత్ సింటాక్స్ ఉంది1 కోసం ప్రస్తుత పాయింటర్‌ను అటామిక్‌గా ప్రచురించలేకపోయింది1 కోసం పబ్లిక్ పాయింటర్‌ను అటామిక్‌గా ప్రచురించలేకపోయిందిట్రీ ఇన్‌స్టాల్ రిసీప్ట్‌ను అటామిక్‌గా ప్రచురించలేకపోయింది1 లో రక్షించబడిన స్టేజింగ్ డైరెక్టరీని సృష్టించలేకపోయిందికాంపోనెంట్ గమ్యం 1 ను సృష్టించలేకపోయిందిపబ్లిక్ బైనరీ డైరెక్టరీ 1 ను సృష్టించలేకపోయిందిఇన్‌స్టాలర్ వర్క్‌స్పేస్‌ను సృష్టించలేకపోయిందిట్రీ రిసీప్ట్ డైరెక్టరీ 1 ను సృష్టించలేకపోయిందిధృవీకరించిన 1 డిస్క్ ఇమేజ్‌ను అన్‌మౌంట్ చేయలేకపోయిందిఖాళీ ట్రీ అన్‌ఇన్‌స్టాల్ రిసీప్ట్‌ను వదలలేకపోయింది1ను డౌన్‌లోడ్ చేసి ధృవీకరించడం సాధ్యం కాలేదు. మీ కనెక్షన్‌ను సరిచూడండి లేదా ఈ సూచన పాటించండి: 2. తర్వాత మళ్ళీ ప్రయత్నించండి.1 నుండి డౌన్‌లోడ్ చేయడం సాధ్యం కాలేదు; పైన ఉన్న ఏదైనా లోపాన్ని సరిచూసి మళ్ళీ ప్రయత్నించండి1 ను దాని కంటెంట్-అడ్రస్ గమ్యంలోకి వెలికితీయలేకపోయిందిధృవీకరించబడిన 1 ఆర్కైవ్‌ను వెలికితీయలేకపోయింది.1 ను 2 లో ఇన్‌స్టాల్ చేయలేకపోయిందిజర్నల్ ఇన్‌స్టాలేషన్ నిర్వహణను చేపట్టే ముందు ఇన్‌స్టాల్ రిసీప్ట్ కాపీని ఉంచుకోలేకపోయింది. ఏమీ మారలేదు.1 ను ఎగ్జిక్యూటబుల్ చేయలేకపోయింది1 ఇన్‌స్టాల్ హ్యాండ్లర్‌ను ఎగ్జిక్యూటబుల్ చేయలేకపోయింది1 అన్‌ఇన్‌స్టాల్ హ్యాండ్లర్‌ను ఎగ్జిక్యూటబుల్ చేయలేకపోయిందిడౌన్‌లోడ్ అయిన 1 డిస్క్ ఇమేజ్‌ను మౌంట్ చేయలేకపోయింది1 కోసం మౌంట్ పాయింట్‌ను సిద్ధం చేయలేకపోయిందిఇన్‌స్టాలర్ రన్‌టైమ్‌ను సిద్ధం చేయలేకపోయిందిప్యాకేజీ రిసీప్ట్ సెక్షన్‌ను కాపాడలేకపోయింది1 కోసం ప్యాకేజీ రిసీప్ట్ సెక్షన్‌ను కాపాడలేకపోయింది1 కోసం ప్యాకేజీ రిసీప్ట్ సెక్షన్‌ను కాపాడలేకపోయింది1 రిసీప్ట్ సెక్షన్‌ను కాపాడలేకపోయిందిమారని 1 రిసీప్ట్ సెక్షన్‌ను కాపాడలేకపోయిందిఇన్‌స్టాలర్ వర్క్‌స్పేస్‌ను రక్షించలేకపోయిందిప్యాకేజీ రిసీప్ట్‌ను ప్రచురించలేకపోయిందిప్యాకేజీ అన్‌ఇన్‌స్టాల్ రిసీప్ట్‌ను ప్రచురించలేకపోయిందిరిఫ్రెష్ చేసిన ప్యాకేజీ రిసీప్ట్‌ను నిల్వ చేయలేకపోయిందిప్యాకేజీ రిసీప్ట్ హెడర్‌ను ప్రచురించలేకపోయిందిట్రీ రిసీప్ట్ హెడర్‌ను ప్రచురించలేకపోయిందిట్రీ అన్‌ఇన్‌స్టాల్ రిసీప్ట్‌ను ప్రచురించలేకపోయిందిప్యాకేజీ 1 ను క్వెరీ చేయలేకపోయింది1 కోసం ప్యాకేజీ గుర్తింపును క్వెరీ చేయలేకపోయింది1 ను చదవలేకపోయింది1 కోసం ప్యాకేజీ గుర్తింపును చదవలేకపోయిందిప్యాకేజీ రిసీప్ట్‌ను చదవలేకపోయింది1 ప్యాకేజీ ఇన్‌స్టాల్ చేసిన ఫైల్స్‌ను చదవలేకపోయింది.లేని పాయింటర్ 1 ను నమోదు చేయలేకపోయిందిఉన్న పాత్ 1 ను నమోదు చేయలేకపోయిందిఉన్న పాయింటర్ 1 ను నమోదు చేయలేకపోయింది1 స్థితిని నమోదు చేయలేకపోయిందివేచి ఉన్న జర్నల్ ఇన్‌స్టాల్‌ను నమోదు చేయలేకపోయిందిపూర్తయిన ట్రీ రిసీప్ట్‌ను తీసివేయలేకపోయింది1; అసంపూర్ణ పేలోడ్‌ను 2 వద్ద తీసివేయలేకపోయిందిజర్నల్ యాజమాన్య పాయింటర్లను తీసివేయలేకపోయిందిఇన్‌స్టాల్ చేసిన జర్నల్ సాఫ్ట్‌వేర్ వెర్షన్‌లను తీసివేయలేకపోయింది1 ప్యాకేజీని తీసివేయడం సాధ్యం కాలేదు; పైన ఉన్న అవుట్‌పుట్‌ను సరిచూడండి1 ప్రస్తుత పాయింటర్‌ను తీసివేయలేకపోయిందిమీ షెల్ స్టార్టప్ ఫైల్స్ నుండి జర్నల్ 1 పంక్తులను తీసివేయలేకపోయింది1 పేలోడ్‌ను తీసివేయలేకపోయింది1 పబ్లిక్ పాయింటర్‌ను తీసివేయలేకపోయిందిప్యాకేజీ రిసీప్ట్ స్థితిని ఉంచుకోలేకపోయిందిప్యాకేజీ రిసీప్ట్ స్థితిని ఉంచుకోలేకపోయింది1 కోసం ప్రస్తుత పాయింటర్‌ను స్టేజ్ చేయలేకపోయిందిహ్యాండ్లర్ రోల్‌బ్యాక్ స్థితిని స్టేజ్ చేయలేకపోయింది1 ను 2 లో స్టేజ్ చేయలేకపోయిందిఇన్‌స్టాలర్ రన్‌టైమ్‌ను స్టేజ్ చేయలేకపోయిందిప్యాకేజీ కాంపోనెంట్ రిసీప్ట్‌ను స్టేజ్ చేయలేకపోయిందిప్యాకేజీ రిసీప్ట్‌ను స్టేజ్ చేయలేకపోయిందిప్యాకేజీ రిసీప్ట్ చదవడానికి తాత్కాలిక ఫైల్‌ను సిద్ధం చేయలేకపోయిందిపాయింటర్ రోల్‌బ్యాక్ స్థితిని స్టేజ్ చేయలేకపోయింది1 కోసం పబ్లిక్ పాయింటర్‌ను స్టేజ్ చేయలేకపోయిందిరిఫ్రెష్ చేయబడిన ప్యాకేజీ రిసీప్ట్‌ను స్టేజ్ చేయలేకపోయింది1 కోసం సేవ రోల్‌బ్యాక్‌ను స్టేజ్ చేయలేకపోయిందిసేవ రోల్‌బ్యాక్ స్థితిని స్టేజ్ చేయలేకపోయిందిప్యాకేజీ రిసీప్ట్ హెడర్‌ను స్టేజ్ చేయలేకపోయిందివేచి ఉన్న జర్నల్ రిసీప్ట్‌ను స్టేజ్ చేయలేకపోయింది1 రిసీప్ట్ సెక్షన్‌ను స్టేజ్ చేయలేకపోయిందిట్రీ ఇన్‌స్టాల్ రిసీప్ట్‌ను స్టేజ్ చేయలేకపోయిందిట్రీ రిసీప్ట్ హెడర్‌ను స్టేజ్ చేయలేకపోయిందిట్రీ అన్‌ఇన్‌స్టాల్ రిసీప్ట్‌ను స్టేజ్ చేయలేకపోయిందిఇన్‌స్టాల్ అయిన 1 ఫైల్స్‌ను సంతకం చేసిన రిలీజ్‌తో ధృవీకరించలేకపోయింది. కొత్త రిలీజ్ ఇన్‌స్టాల్ చేయండి.ఇన్‌స్టాలర్ రన్‌టైమ్‌ను రాయలేకపోయింది1 కోసం క్రిప్టోగ్రాఫిక్ ధృవీకరణ విఫలమైందిmac యాప్‌లను ఇన్‌స్టాల్ చేయడానికి 1 అవసరం1 కోసం ప్రస్తుత పాత్ ఉంది, కానీ అది ప్లాట్‌ఫామ్ నిర్వహించే సింలింక్ కాదు1 కోసం ప్రస్తుత పాయింటర్ దాని రిసీప్ట్‌తో సరిపోలేదుడెస్క్‌టాప్ ఆర్టిఫ్యాక్ట్ digest చెల్లదుడెస్క్‌టాప్ ఆర్టిఫ్యాక్ట్ ఎంట్రీలో 1 లేదుడెస్క్‌టాప్ ఆర్టిఫ్యాక్ట్‌ల అర్రే చెల్లదుడెస్క్‌టాప్ Cargo.lock digest చెల్లదుడెస్క్‌టాప్ స్థానిక ఆర్టిఫ్యాక్ట్ ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుడెస్క్‌టాప్ స్థానిక గుర్తింపు ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుడెస్క్‌టాప్ స్థానిక మానిఫెస్ట్డెస్క్‌టాప్ స్థానిక మానిఫెస్ట్‌లో ఎంచుకున్న ఆర్టిఫ్యాక్ట్‌ల నకలు ఉందిడెస్క్‌టాప్ స్థానిక మానిఫెస్ట్ చెల్లదు (1)డెస్క్‌టాప్ స్థానిక మానిఫెస్ట్‌లో 1 లేదుడెస్క్‌టాప్ స్థానిక మానిఫెస్ట్‌లో ఎంచుకున్న ఆర్టిఫ్యాక్ట్ లేదుడెస్క్‌టాప్ స్థానిక మానిఫెస్ట్ 1 కు మద్దతు లేదుడెస్క్‌టాప్ స్థానిక సంతకండెస్క్‌టాప్ ఎంచుకున్న ఫైల్ పేరు దాని ప్రొడ్యూసర్ మార్గంతో సరిపోలేదుడెస్క్‌టాప్ ఎంచుకున్న మార్గం చెల్లదు  - desktop: solstone డెస్క్‌టాప్ యాప్ (పాత్ర: desktop, వెర్షన్: 1)
డెస్క్‌టాప్ సోర్స్ కమిట్ చెల్లదు1 డిస్క్ ఇమేజ్solstone ముందుకు మాత్రమే అప్‌డేట్ అవుతుంది (1 అనేది 2 కంటే పాతది). ఏమీ మారలేదు. మీరు 3 ఇచ్చి ఉంటే, తాజా రిలీజ్ ఇన్‌స్టాల్ చేయడానికి అది లేకుండా ఇన్‌స్టాలర్‌ను మళ్ళీ నడపండి.డౌన్‌లోడ్1 డౌన్‌లోడ్ విఫలమైంది; పైన ఉన్న ఏదైనా లోపాన్ని సరిచూసి మళ్ళీ ప్రయత్నించండి1 డౌన్‌లోడ్ అవుతోందిDebian ప్యాకేజీ వెర్షన్‌లను పోల్చడానికి 1 అవసరంప్యాకేజీ యాజమాన్యం గుర్తించడానికి 1 అవసరం1 కోసం ఎగ్జిక్యూటబుల్ దాని రిసీప్ట్‌తో సరిపోలేదు1 కోసం ఎగ్జిక్యూటబుల్ యాజమాన్యంలో లేదుఎగ్జిక్యూటబుల్ 1 అన్‌ప్యాక్ అయిన ట్రీలో కనబడలేదు1 వద్ద యాప్ బండిల్ ఉండాలి1 ను డౌన్‌లోడ్ చేయలేకపోయిందిజర్నల్ సెటప్ కోసం పరీక్ష ప్యాకేజీ రూట్ అవసరం2 ప్యాకేజీలోని 1 ఫైల్ సంతకం చేసిన రిలీజ్‌తో సరిపోలడం లేదు.సెటప్ పూర్తి చేయండి: 1 2సెటప్ పూర్తి చేయండి: 12ఇప్పుడే తెరిచిన బ్రౌజర్‌లో సెటప్ పూర్తి చేయండి. దాన్ని మూసివేస్తే, నడపండి: 1 2మరో కంప్యూటర్ నుండి, జర్నల్ పోర్ట్‌లను 1 మీదుగా ఫార్వర్డ్ చేయండి:2 ప్యాకేజీ నుండి 1 లేదు, లేదా అది సాధారణ ఫైల్ కాదు.1 ప్యాకేజీని ఇన్‌స్టాల్ చేయడం సాధ్యం కాలేదు; పైన ఉన్న అవుట్‌పుట్‌ను సరిచూడండి1 స్కీమ్ loopback హోస్ట్‌లకు మాత్రమే అనుమతించబడింది: 23 నుండి 1 స్థితి 23 డౌన్‌లోడ్ అవుతుండగా 1 స్థితి 21 హోస్ట్ ఆమోదించబడలేదు: 2ప్రస్తుత పాయింటర్ ప్రచురణకు ముందు కావాలని పెట్టిన వైఫల్యంకావాలని పెట్టిన ట్రీ అన్‌ఇన్‌స్టాల్ అంతరాయంఇన్‌స్టాల్ పూర్తయింది.ఇన్‌స్టాల్ డైరెక్టరీ: 11 కోసం ఇన్‌స్టాల్ హ్యాండ్లర్ విఫలమైంది1 కోసం ఇన్‌స్టాల్ హ్యాండ్లర్ లేదు1 కోసం ఇన్‌స్టాల్ రిసీప్ట్ పాత్ర తప్పు1 కోసం ఇన్‌స్టాల్ రిసీప్ట్ ఆకృతి తప్పు1 కోసం ఇన్‌స్టాల్ రిసీప్ట్‌లో యాజమాన్యం నకలు ఉందిఇన్‌స్టాల్ రిసీప్ట్ చదవగలిగే సాధారణ ఫైల్ కాదుఇన్‌స్టాల్‌కు అంతరాయం కలిగింది; ఉన్న యాప్ ఏదీ భర్తీ కాలేదుఇన్‌స్టాల్‌కు అంతరాయం కలిగింది. మళ్ళీ ప్రయత్నించే ముందు ఇన్‌స్టాల్ చేసిన ఫైల్‌లు, రిసీప్ట్‌లను ఉంచుకోండిఇన్‌స్టాల్‌కు అంతరాయం కలిగిందిఇన్‌స్టాల్ అయిన ఫైల్స్ ఉన్నాయి, యాజమాన్య రిసీప్ట్ లేదుఇన్‌స్టాల్ చేసిన జర్నల్ ప్యాకేజీ 1 పాత్రతో నమోదు అయి ఉందిఇన్‌స్టాల్ అయిన ప్యాకేజీ 1 కు ఏకైక ప్యాకేజీ రిసీప్ట్ లేదుఇన్‌స్టాల్ అయిన ప్యాకేజీ 1 ఉద్దేశించిన రిసీప్ట్‌తో సరిపోలేదుఇన్‌స్టాల్ అయిన ప్యాకేజీ 1 పేలోడ్ రిసీప్ట్‌తో సరిపోలేదుఇన్‌స్టాల్ అయిన ప్యాకేజీ 1 రిసీప్ట్ దశ చెల్లదుఇన్‌స్టాల్ అయిన ప్యాకేజీ 1 కు యాజమాన్య రిసీప్ట్ లేదుఇన్‌స్టాల్ అయిన ప్యాకేజీ 1 ఆర్కిటెక్చర్ 2 ఊహించనిదిఇన్‌స్టాల్ అయిన ప్యాకేజీ గుర్తింపు అభ్యర్థి 1 తో సరిపోలలేదుఇన్‌స్టాల్ చేసిన 1 ప్యాకేజీ వెర్షన్ 2, ఇన్‌స్టాల్ చేయబోయే వెర్షన్ 3 కంటే కొత్తది1 కోసం ఇన్‌స్టాల్ స్థితికి ప్లాట్‌ఫామ్ రిసీప్ట్ లేదు; ఇన్‌స్టాల్ అయిన ఫైల్స్‌ను కాపాడండి; ప్లాట్‌ఫామ్ యాజమాన్యం నిర్ధారించలేంఈ అప్‌డేట్ కోసం ఇన్‌స్టాల్ అయిన 1 అప్‌డేట్ ధృవీకరణ సాధనాన్ని నిర్ధారించడం సాధ్యం కాలేదుకాంపోనెంట్ ఎంపిక '1' చెల్లదుకాంపోనెంట్ ఎంపిక '1' చెల్లదు (మెనూ దాటవేయడానికి, నడపండి: 2; ఎంపికలు: 3)ఇన్‌స్టాలర్ ఆరిజిన్ చెల్లదు: 1loopback ఆరిజిన్ చెల్లదు: 1ప్లాట్‌ఫామ్ వెర్షన్ చెల్లదు: 1రిలీజ్ లేన్ చెల్లదు: 11 ఇప్పటికే ఇన్‌స్టాల్ అయి ఉంది. అప్‌డేట్‌లు యాప్‌లోనే జరుగుతాయి.1 అందుబాటులో ఉన్న యాప్‌ల డైరెక్టరీ కాదు'1' ఎంపికల్లో ఒకటి కాదు.
1లో రాయడం సాధ్యం కాదు. యాప్‌ను డౌన్‌లోడ్ చేసి 2తో అక్కడికి తరలించండిరెండు ఇన్‌స్టాల్‌లు ఒకేసారి నడవకుండా ఉండటానికి ఇది అవసరంప్రతి డౌన్‌లోడ్‌ను తనిఖీ చేయడానికి ఇది అవసరంప్రతి డౌన్‌లోడ్‌ను అన్‌ప్యాక్ చేయడానికి ఇది అవసరంఅది 1 నుండి ఇన్‌స్టాల్ అవ్వలేదుదాని ప్రస్తుత పాయింటర్ చదవలేనిదిప్రస్తుత వెర్షన్ సింలింక్ దాని సొంత ట్రీ బయటకు చూపిస్తోందిదాని ఇన్‌స్టాల్ రిసీప్ట్ సంతకం ధృవీకరణను నమోదు చేయలేదుదాని ఇన్‌స్టాల్ రిసీప్ట్ స్కీమాకు మద్దతు లేదుదాని ఇన్‌స్టాల్ రిసీప్ట్‌లో ఒకే 1 లేదుదాని ఇన్‌స్టాల్ రిసీప్ట్ చదవగలిగే ఫైల్ కాదుదాని ఇన్‌స్టాల్ రిసీప్ట్ ట్రీ ఇన్‌స్టాల్ కోసం కాదుదాని ఇన్‌స్టాల్ రిసీప్ట్ చాలా పెద్దదిదాని ఇన్‌స్టాల్ రిసీప్ట్ చెల్లని వెర్షన్‌ను నమోదు చేసిందిదాని ఇన్‌స్టాల్ రిసీప్ట్ మద్దతు లేని పాత్రను లేదా సెటప్ స్థితిని నమోదు చేసిందిదాని ఇన్‌స్టాల్ రిసీప్ట్ రిలీజ్ లేన్‌ను నమోదు చేయలేదుదాని జర్నల్ కమాండ్ దాని ఇన్‌స్టాల్ రిసీప్ట్‌లోని వెర్షన్‌ను చెప్పదుదాని జర్నల్ కమాండ్ లేదుదాని వెర్షన్ డైరెక్టరీ లేదా ప్రస్తుత పాయింటర్ లేదుjournal చెక్‌సమ్ sidecarjournal చెక్‌సమ్ sidecar ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుjournal చెక్‌సమ్ sidecar చెల్లదు (1)journal చెక్‌సమ్ sidecar లో అవసరమైన ఫైల్ 1 లేదుjournal క్లీన్ అన్‌ఇన్‌స్టాల్ విఫలమైందిjournal కమాండ్ దాని యాజమాన్య ట్రీతో సరిపోలేదుjournal ప్రస్తుత పాయింటర్ యాజమాన్యంలో లేదుjournal ప్రస్తుత పాయింటర్ చదవలేనిదిjournal ప్రస్తుత పాయింటర్ దాని యాజమాన్య ట్రీని వదిలి వెళ్తుందిjournal ప్రస్తుత టార్గెట్ లేదుjournal ఇన్‌స్టాల్ రిసీప్ట్ ఇన్‌స్టాల్ స్థితితో సరిపోలేదుjournal ఇన్‌స్టాల్ పూర్తి కాలేదు; పైన ఉన్న దాని అవుట్‌పుట్ చూడండిjournal లాంచర్ ఇన్‌స్టాల్ స్థితితో సరిపోలేదుjournal లాంచర్ వెర్షన్ దాని రిసీప్ట్‌తో సరిపోలేదుjournal కనిష్ఠ బూట్‌స్ట్రాప్ రివిజన్ చెల్లదుjournal స్థానిక ఫైల్ మ్యాప్ ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుjournal స్థానిక గుర్తింపు ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుjournal స్థానిక మానిఫెస్ట్journal స్థానిక మానిఫెస్ట్ చెల్లదు (1)journal స్థానిక మానిఫెస్ట్‌లో 1 లేదుjournal స్థానిక మానిఫెస్ట్‌లో అవసరమైన ఫైల్ 1 లేదుjournal స్థానిక సంతకంjournal పేలోడ్‌లో మద్దతు లేని సింలింక్ ఉందిjournal రిలీజ్ కమిట్ చెల్లదుjournal రిలీజ్ ఫీల్డ్ 1 ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుjournal రిలీజ్ గుర్తింపు ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుjournal రిలీజ్ లాక్ digest చెల్లదుjournal రిలీజ్ మెటాడేటాjournal రిలీజ్ మెటాడేటా చెల్లదు (1)journal ఎంచుకున్న ఫైల్ పేరు దాని ప్రొడ్యూసర్ మార్గంతో సరిపోలేదుjournal ఎంచుకున్న మార్గం చెల్లదుjournal సెటప్ పూర్తి కాలేదు; పైన ఉన్న దాని అవుట్‌పుట్ చూడండి. సమస్య సరిదిద్దిన తర్వాత, అదే 1 కమాండ్‌ను మళ్ళీ నడపండి. మోడల్ ఇన్‌స్టాల్ పూర్తి కాకపోతే, ముందు 2 3 నడపండి.  - journal: solstone జర్నల్ (పాత్ర: journal/cli, వెర్షన్: 1)
మీ జర్నల్ మీ బ్రౌజర్‌లో తెరుచుకుంటుంది. దాని సొంత విండోకు డెస్క్‌టాప్ లైబ్రరీలను ఇన్‌స్టాల్ చేయడానికి 1 నడపండి.మీ జర్నల్ మీ బ్రౌజర్‌లో తెరుచుకుంటుంది. ఈ కంప్యూటర్‌లో జర్నల్ విండో వాడటానికి, దాని AppArmor ప్రొఫైల్‌తో solstone డెస్క్‌టాప్ సిస్టమ్ ప్యాకేజీని ఇన్‌స్టాల్ చేయండి.తాజా ప్లాట్‌ఫామ్ వెర్షన్ చెల్లదుతాజా వెర్షన్ స్పందన ఆకృతి తప్పుmacos డౌన్‌లోడ్ అయిన 1 ను అంగీకరించలేదుmacos డౌన్‌లోడ్ అయిన 1 డిస్క్ ఇమేజ్‌ను అంగీకరించలేదుmacos ఇన్‌స్టాల్ అయిన 1 ను అంగీకరించలేదుmacos వెర్షన్ తెలుసుకోలేకపోయిందిmacos వెర్షన్ 1 కు మద్దతు లేదుమానిఫెస్ట్ కేటలాగ్ నిర్దేశాంకం అడిగిన నిర్దేశాంకంతో సరిపోలేదుమానిఫెస్ట్‌లో 1కు అనుమతించిన దానికంటే ఎక్కువ అంకెలు ఉన్నాయిమానిఫెస్ట్ 1 చెల్లదుమానిఫెస్ట్‌లో నకలు కీలు ఉన్నాయి (1)మానిఫెస్ట్‌లో అవసరమైన ఫీల్డ్ 1 లేదుమానిఫెస్ట్ లేన్ అడిగిన లేన్‌తో సరిపోలేదుమానిఫెస్ట్ లేన్ చెల్లదుమానిఫెస్ట్ కనిష్ఠ ఇన్‌స్టాలర్ రివిజన్ చెల్లదుమానిఫెస్ట్ ప్లాట్‌ఫామ్ కీ ఐడి లోపల ఉన్న పిన్‌తో సరిపోలేదుమానిఫెస్ట్ ప్లాట్‌ఫామ్ కీ ఐడి చెల్లదుమానిఫెస్ట్ ప్లాట్‌ఫామ్ వెర్షన్ అడిగిన నిర్దేశాంకంతో సరిపోలేదుమానిఫెస్ట్ ప్లాట్‌ఫామ్ వెర్షన్ చెల్లదుమానిఫెస్ట్ ప్రోటోకాల్ వెర్షన్ 1 అయి ఉండాలిమానిఫెస్ట్‌ను RFC 8785 స్కీమా వైట్‌లిస్ట్ పార్సర్ తిరస్కరించింది (1)మానిఫెస్ట్‌కు కనిష్ఠ ఇన్‌స్టాలర్ రివిజన్ 1 అవసరం (ప్రస్తుత ఇన్‌స్టాలర్ రివిజన్ 2)ధృవీకరణ సమయంలో 1 అందుబాటులో లేకుండా పోయింది. ఇన్‌స్టాలర్‌ను మళ్ళీ నడపండి.tmux కోసం solstone‌ను solstone యాప్‌లోకి తరలించాలా? 1 లేదా 2 అని జవాబివ్వండి: బహుళ హాప్ రీడైరెక్ట్ లేదా 200 కాని కోడ్ (1) 2 నుండిdesktop కాంపోనెంట్‌కు స్థానిక అథారిటీ 1 '2', ఆశించిన పిన్ '3:4'తో సరిపోలలేదు4 కాంపోనెంట్‌కు స్థానిక అథారిటీ 1 '2', ఆశించిన పిన్ '3'తో సరిపోలేదు1 కు విలువ అవసరం1 కు విలువ అవసరం; చూడండి 21కు డైరెక్టరీ పూర్తి పాత్ అవసరం1 2 కు 3 అవసరం, అది కనబడలేదు. ఏమీ మార్చబడలేదు. సరిచేయడానికి: 4 ను మినహాయించండి, ఇన్‌స్టాలర్ తన డిఫాల్ట్ ట్రీ మార్గం వాడుతుంది.రెండూతర్వాత మీ యాప్ మెనూ నుంచి solstone తెరవండి. జర్నల్ ట్యాబ్ ఈ కంప్యూటర్‌లోని జర్నల్‌ను కనుగొంటుంది లేదా మరో కంప్యూటర్‌లోని జర్నల్ నుంచి పెయిరింగ్ లింక్‌ను స్వీకరిస్తుంది.కాంపోనెంట్ ఎంపిక చేయబడలేదుకాంపోనెంట్ ఎంపిక చేయబడలేదు (మెనూ దాటవేయడానికి, నడపండి: 1; ఎంపికలు: 2)అప్‌గ్రేడ్ కోసం ఇన్‌స్టాల్ అయిన కాంపోనెంట్‌లు ఏవీ కనబడలేదు2 మరియు 3 11. మీ జర్నల్‌లో ఏదీ తీసివేయబడలేదు. 2 అదే 3 కమాండ్‌ను మళ్లీ నడపండి. దీంతో జర్నల్ ఇన్‌స్టాలేషన్ పూర్తవుతుంది.గమనిక: 1గమనిక: 1 ఇన్‌స్టాల్ అయింది, కానీ దాని డిస్క్ ఇమేజ్ మౌంట్ అయి ఉంది.ఈ కంప్యూటర్‌లో, మీరు యాప్‌లో వాటిని ఆన్ చేసే వరకు solstone యాప్ మీ స్క్రీన్, ఆడియో లేదా డెస్క్‌టాప్ కార్యకలాపాన్ని స్వీకరించదు.పై సమస్య పరిష్కారమైన తర్వాతపై సమస్య పరిష్కారమైన తర్వాతsolstone డౌన్‌లోడ్ చేయడానికి వాటిలో ఒకటి అవసరంఆపరేటింగ్ సిస్టమ్ 1 కు solstone మద్దతు ఇవ్వదులేదా మీ యాప్ మెనూ నుంచి solstone తెరవండి. జర్నల్ ట్యాబ్ మీ జర్నల్‌ను కనుగొంటుంది. కనెక్ట్ కావడానికి ఒక్కసారి నొక్కండి.ఆరిజిన్ ఆమోదించబడలేదు: 1ప్యాకేజీ కమాండ్ నడవడానికి ముందు ఆమోదం అవసరంప్యాకేజీ కమాండ్ ప్లాన్ వాడదగినది కాదుప్యాకేజీ కమాండ్ ఆమోదించబడలేదుప్యాకేజీ డేటాబేస్ 1 కోసం పేలోడ్ రిసీప్ట్‌ను నిర్ధారించలేదు1 కోసం ప్యాకేజీ డేటాబేస్ గుర్తింపు దాని రిసీప్ట్‌తో సరిపోలేదుప్యాకేజీ సహాయక ప్రోగ్రామ్ 1 కోసం ప్యాకేజీ పనిని సిద్ధం చేయలేకపోయిందిప్యాకేజీ సహాయక ప్రోగ్రామ్‌కు పంపిన PING విఫలమైందిప్యాకేజీ సహాయక ప్రోగ్రామ్ స్క్రిప్ట్ 1 వద్ద కనిపించలేదు1 కోసం ప్యాకేజీ గుర్తింపు ఆకృతి తప్పుప్యాకేజీ పనులకు 1 యాక్సెస్ అవసరం; 2 నడపండి, తర్వాత మళ్ళీ ప్రయత్నించండి, లేదా ట్రీ మార్గం వాడండిప్యాకేజీ పనులకు 1 అవసరం; దాన్ని ఇన్‌స్టాల్ చేయండి లేదా ట్రీ మార్గం వాడండిప్యాకేజీ నిర్వహించే జర్నల్ లాంచర్ అందుబాటులో లేదుప్యాకేజీ నిర్వహించే 1 లాంచర్ అందుబాటులో లేదుప్యాకేజీ క్వెరీ మద్దతు లేని స్థితిని ఇచ్చిందిప్యాకేజీ లేదని క్వెరీ తెలిపిన సమాధానం సరైన ఆకృతిలో లేదుప్యాకేజీ క్వెరీ ఇచ్చిన గుర్తింపు సరైన ఆకృతిలో లేదుప్యాకేజీ క్వెరీ ఇచ్చిన అవుట్‌పుట్ సరైన ఆకృతిలో లేదు1 కోసం ప్యాకేజీ రిసీప్ట్ ఈ హోస్ట్ మార్గంతో సరిపోలేదు1 కోసం ప్యాకేజీ రిసీప్ట్ ఆకృతి తప్పు1 కోసం ప్యాకేజీ రిసీప్ట్‌ను ప్యాకేజీ డేటాబేస్ నిర్ధారించలేదుప్యాకేజీ రిసీప్ట్ చదవగలిగే సాధారణ ఫైల్ కాదుప్యాకేజీ 1 ఇన్‌స్టాల్ అయి ఉందిప్యాకేజీ మార్గానికి 1 అవసరం; దాన్ని ఇన్‌స్టాల్ చేయండి లేదా ట్రీ మార్గం వాడండి1 కోసం ప్యాకేజీ స్థితికి యాజమాన్య రిసీప్ట్ లేదు1 కోసం ప్యాకేజీ స్థితిని 2 తో పరిశీలించాలి1 పేలోడ్ డైరెక్టరీ ఇన్‌స్టాలేషన్‌లో భాగం కాదుప్లాట్‌ఫామ్ కేటలాగ్ప్లాట్‌ఫామ్ సంతకంప్రివ్యూ పూర్తయింది; మార్పులు ఏవీ చేయబడలేదు.ప్రివ్యూ పూర్తయింది; మార్పులు ఏవీ చేయబడలేదుప్రొడక్షన్ ఇన్‌స్టాలర్ ఆరిజిన్ 1 అయి ఉండాలిపబ్లిక్ పాత్ 1 ఉంది, కానీ అది ప్లాట్‌ఫామ్ నిర్వహించే సింలింక్ కాదు1 పబ్లిక్ లింక్ దాని రిసీప్ట్‌తో సరిపోలలేదు1. రికవరీ పూర్తికాలేదు. పరిశీలన కోసం పేలోడ్, రిసీప్ట్‌లను భద్రపరచండి1 నుండి రీడైరెక్ట్ స్పందనలో Location హెడర్ లేదురీడైరెక్ట్ స్కీమ్ లేదా అథారిటీ మార్పుకు అనుమతి లేదు1, 2 స్థానాల్లో ఈ కంప్యూటర్ 3 లాగిన్ పేరు, చిరునామా పెట్టండి. ఆ టర్మినల్‌ను తెరిచి ఉంచండి. రెండో పోర్ట్ ద్వారా ఈ కంప్యూటర్‌లోని ఏజెంట్ మీ మరో కంప్యూటర్ బ్రౌజర్ నుంచి కనెక్షన్‌ను పూర్తి చేసుకోగలదు.1, 2 స్థానాల్లో ఈ కంప్యూటర్ 3 లాగిన్ పేరు, చిరునామా పెట్టండి. ఆ టర్మినల్‌ను తెరిచి ఉంచండి. తర్వాత మరో కంప్యూటర్‌లో 45 తెరవండి. రెండో పోర్ట్ ద్వారా ఈ కంప్యూటర్‌లోని ఏజెంట్ ఆ బ్రౌజర్ నుంచి కనెక్షన్‌ను పూర్తి చేసుకోగలదు.1 స్పందన 2 బైట్‌లను దాటిందిఫైళ్లు ఏ ప్యాకేజీకి చెందినవో గుర్తించడానికి 1 అవసరంఇప్పుడుఇప్పుడుsolstone వాడే వ్యక్తిగా ఇన్‌స్టాలర్‌ను నడపండి, లేదా 1 ఇచ్చి సేవలను ఆ వ్యక్తిగా సెటప్ చేయండిఅదే 1 కమాండ్‌ను మళ్ళీ నడపండి.ఈ ప్యాకేజీ కమాండ్‌ను నడపాలా? 1 లేదా 2 అని సమాధానం ఇవ్వండిస్కీమా 1 మానిఫెస్ట్‌లో 1 ఉండకూడదుస్కీమా 2 మానిఫెస్ట్‌లో 1 లేదుస్కీమా 2 మానిఫెస్ట్ వెర్షన్ components.journal.version కు సమానం అయి ఉండాలి1-3లో ఒకటి ఎంచుకోండి లేదా జర్నల్ యాప్‌ను మాత్రమే ఎంచుకోవడానికి 1 నొక్కండి: కాంపోనెంట్‌లను నంబర్‌తో ఎంచుకోండి (1-3) లేదా జర్నల్‌ను మాత్రమే ఎంచుకోవడానికి 1 నొక్కండి: కాంపోనెంట్‌లను నంబర్‌తో ఎంచుకోండి (1-4) లేదా జర్నల్‌ను మాత్రమే ఎంచుకోవడానికి 1 నొక్కండి: ఎంచుకున్న బైనరీ 1 సేవ తీసివేతకు అందుబాటులో లేదుఎంచుకున్న కాంపోనెంట్‌లు విజయవంతంగా అన్‌ఇన్‌స్టాల్ అయ్యాయిఎంచుకున్న mac యాప్‌లు విజయవంతంగా ఇన్‌స్టాల్ అయ్యాయి. సెటప్ పూర్తి చేసి అప్‌డేట్‌లు స్వీకరించడానికి వాటిని తెరవండి.1 సేవ ఆపరేషన్ విఫలమైంది; పైన ఉన్న డయాగ్నస్టిక్స్ చూడండి1 కోసం సేవ తీసివేత విఫలమైందిసేవను సెటప్ చేయడం, ప్రారంభించడం దాటవేశారు (1).2 కోసం 1 సరిపోలలేదు (ఆశించిన విలువ 3, వచ్చిన విలువ 4)
linux కోసం solstone:

mac కోసం solstone:
solstone for tmux సాధనాన్ని solstone యాప్‌లోకి తరలించడం సాధ్యం కాలేదు; అది ఉన్న చోటే ఉందిsolstone for tmux ఇంకా తరలించబడలేదు; తర్వాత మళ్ళీ అప్‌గ్రేడ్ నడపండిsolstone for tmux అలాగే ఉంచాం; తరలింపుకు ఆమోదం లభించలేదుsolstone for tmux సాధనాన్ని solstone యాప్‌లోకి తరలించాం, కానీ పాత ఇన్‌స్టాలేషన్‌ను తీసివేయడం సాధ్యం కాలేదుtmux కోసం solstone తరలించబడలేదు: దానికి అవసరమైన సెట్టింగ్ సేవ్ కాలేదుtmux కోసం solstone, solstone యాప్‌లోకి తరలించబడలేదు. దాన్ని తరలించడానికి ఈ ఇన్‌స్టాలర్‌ను root ఖాతాతో కాకుండా మీ సొంత ఖాతాతో నడపండి.tmux కోసం solstone, solstone యాప్‌లోకి తరలించబడలేదు: ఈ కంప్యూటర్‌లో ఆ తరలింపు ఇంకా అందుబాటులో లేదు.tmux కోసం solstone, solstone యాప్‌లోకి తరలించబడలేదు: 12 సృష్టించలేకపోయిందిmacos లో solstone కు Apple Silicon అవసరంsolstone ప్లాట్‌ఫామ్ కేటలాగ్:
solstone కు macos 15 లేదా తర్వాతిది అవసరం1 ప్రామాణీకరణ విఫలమైందిటర్మినల్ solstone యాప్‌లో భాగం. desktop ఎంచుకోండిటెస్ట్ కోసం గ్లోబల్ ప్యాకేజీ రిసీప్ట్ అప్‌డేట్ విఫలమయ్యేలా చేశారుఆ ఆప్షన్ linux ఇన్‌స్టాల్‌లకు మాత్రమే వర్తిస్తుందిబ్రౌజర్‌ను తెరవడం సాధ్యం కాలేదు. పైన ఉన్న సెటప్ లింక్ తెరవండి.బ్రౌజర్‌ను తెరవడం సాధ్యం కాలేదు. పైన ఉన్న కమాండ్ నడపండి.1 కోసం డెస్క్‌టాప్ యాప్ అందుబాటులో లేదుడౌన్‌లోడ్ అయిన 1 కోడ్ సంతకం చెల్లదుడౌన్‌లోడ్ అయిన 1 బండిల్ ఐడెంటిఫయర్ తప్పుగా ఉందిడౌన్‌లోడ్ అయిన 1 సంతకం బృందం తప్పుగా ఉందిడౌన్‌లోడ్ అయిన 1 సంతకం గుర్తింపును చదవలేకపోయిందిడౌన్‌లోడ్ అయిన 1 డిస్క్ ఇమేజ్ సంతకం చెల్లదు1 ప్యాకేజీ ఇన్‌స్టాల్ చేసిన ఫైల్స్ సంతకం చేసిన రిలీజ్ ఫైల్స్ కావు.ఇన్‌స్టాల్ అయిన 1 కోడ్ సంతకం చెల్లదుఇన్‌స్టాల్ అయిన 1 బండిల్ ఐడెంటిఫయర్ తప్పుగా ఉందిఇన్‌స్టాల్ అయిన 1 సంతకం బృందం తప్పుగా ఉందిఇన్‌స్టాల్ అయిన 1 సంతకం గుర్తింపును చదవలేకపోయింది1 లోని జర్నల్‌ను గుర్తించలేకపోయింది, కాబట్టి ఈ ఇన్‌స్టాలర్ దాన్ని స్వాధీనం చేసుకోలేదు: 2. ఏమీ మార్చబడలేదు. సహాయం కోసం, చూడండి: 31 లోని జర్నల్ 2 లేన్‌ను అనుసరిస్తుంది. అక్కడే ఉంచడానికి, అదే కమాండ్‌ను 3 4 తో మళ్ళీ నడపండి. ఏమీ మార్చబడలేదు.1 లోని జర్నల్ 2 గా ఇన్‌స్టాల్ అయి ఉంది. దాన్ని అప్‌డేట్ చేయడానికి, అదే కమాండ్‌ను 3 4 తో మళ్ళీ నడపండి. ఏమీ మార్చబడలేదు.1 లోని జర్నల్‌ను జర్నల్ సొంత ఇన్‌స్టాలర్ ఇన్‌స్టాల్ చేసింది. ఈ ఇన్‌స్టాలర్‌తో దాన్ని తీసివేయడానికి, ముందు 2 తో ఈ ఇన్‌స్టాలర్‌ను నడపండి. అది జర్నల్‌ను ఉన్న చోటే స్వాధీనం చేసుకుంటుంది, తర్వాత దాన్ని తీసివేయండి. ఏమీ మార్చబడలేదు.1. జర్నల్ ఇన్‌స్టాల్ అయింది, వాడటానికి సిద్ధంగా ఉంది. కానీ ఈ ఇన్‌స్టాలర్ ఆ ఇన్‌స్టాలేషన్‌ను నమోదు చేయలేకపోయింది. పైన చూపిన సమస్య పరిష్కారమైన తర్వాత, దాన్ని నమోదు చేయడానికి అదే 2 కమాండ్‌ను మళ్లీ నడపండి.జర్నల్ ఇన్‌స్టాలర్ ఉన్న ఫైల్స్‌ను ధృవీకరించలేదు.జర్నల్ ఇన్‌స్టాల్ అయింది, కానీ దాని మోడల్ ఇన్‌స్టాల్ పూర్తి కాలేదు. మీ జర్నల్‌లో ఏదీ తీసివేయబడలేదు. దాన్ని పూర్తి చేయడానికి, నడపండి: 1 2, తర్వాత 31. జర్నల్ ఇన్‌స్టాల్ కాలేదు. 2 అదే 3 కమాండ్‌ను మళ్లీ నడపండి.mac యాప్ ఇన్‌స్టాలర్ యాప్‌లను తీసివేయదుmac యాప్ ఇన్‌స్టాలర్ ప్రస్తుత రిలీజ్ ఛానెల్ వాడుతుందిmac యాప్‌లు తమంతట తాము అప్‌డేట్ చేసుకుంటాయి; అప్‌డేట్ చేయడానికి ప్రతి యాప్ తెరవండిmac డౌన్‌లోడ్ రీడైరెక్ట్ ఆకృతి తప్పుmac డౌన్‌లోడ్ తన ఆమోదించబడిన రిలీజ్ ఛానెల్ బయటికి రీడైరెక్ట్ అయిందిప్యాకేజీ డేటాబేస్ 1 ప్యాకేజీకి ఫైల్ కాకుండా మరేదో చూపిస్తోంది: 2.12 ప్యాకేజీ సంతకం చేసిన రిలీజ్‌తో సరిపోలేదు.ఈ కంప్యూటర్‌లోని 1 ప్యాకేజీ 2 కోసం, ఈ రిలీజ్ 3 కోసం.ఈ కంప్యూటర్‌లోని 1 ప్యాకేజీ, 2, ఈ రిలీజ్ కంటే కొత్తది.ఈ కంప్యూటర్‌లోని 1 ప్యాకేజీ పూర్తిగా ఇన్‌స్టాల్ అయి లేదు. ముందుగా 2 నడిపి దాన్ని తనిఖీ చేయండి.ఈ కంప్యూటర్‌లోని 1 ప్యాకేజీ ఇక ఈ ఇన్‌స్టాలర్‌తో అప్‌డేట్ అవుతుంది.అవసరమైన లైబ్రరీలు ఇన్‌స్టాల్ అయి లేవు కాబట్టి solstone యాప్ ఈ కంప్యూటర్‌లో ఇంకా ప్రారంభం కాలేకపోతోంది1. వాటిని 2తో ఇన్‌స్టాల్ చేసి అదే కమాండ్‌ను మళ్లీ నడపండి.solstone యాప్ tmux కోసం solstone‌ను స్వాధీనం చేసుకోలేకపోయింది: 1solstone యాప్ tmux కోసం solstone‌ను స్వాధీనం చేసుకోలేకపోయింది (ఎగ్జిట్ 1)అది ఎంచుకునే వెర్షన్ దాని ఇన్‌స్టాల్ రిసీప్ట్‌తో సరిపోలేదుఅది ఎంచుకునే వెర్షన్ దాని రిలీజ్ నమోదుతో సరిపోలేదుఅది ఎంచుకునే వెర్షన్ digest నమోదు చెల్లదుఅది ఎంచుకునే వెర్షన్‌కు 1 నమోదు లేదుఅది ఎంచుకునే వెర్షన్ నిజమైన డైరెక్టరీ కాదుతర్వాత మీ యాప్ మెనూ నుంచి solstone తెరవండి. జర్నల్ ట్యాబ్ మీ జర్నల్‌ను కనుగొంటుంది. కనెక్ట్ కావడానికి ఒక్కసారి నొక్కండి.తర్వాత ఈ కంప్యూటర్‌లో 1 2 నడపండి. కమాండ్ చూపించే లింక్‌ను ఒక నిమిషంలోపు మరో కంప్యూటర్‌లో తెరవండి.ఈ కంప్యూటర్‌లో 1 వద్ద జర్నల్‌కు మరో ఇన్‌స్టాలేషన్ ఉంది. అది జర్నల్ సొంత ఇన్‌స్టాలర్‌తో చేసినది కాబట్టి ఈ ఇన్‌స్టాలర్ రెండింటిలో దేన్నీ మార్చదు. ఏదీ మార్చలేదు. సహాయం కోసం 2 చూడండి1; ఈ ఇన్‌స్టాలర్ తన ఇన్‌స్టాల్ రిసీప్ట్‌ను 2 వద్ద తిరిగి పెట్టలేకపోయింది1 ఈ ఇన్‌స్టాలర్ దాన్ని స్వాధీనం చేసుకోలేదు. ఏమీ మార్చబడలేదు.1. ఈ ఇన్‌స్టాలర్ మీ జర్నల్ నిర్వహణను చేపట్టలేదు. అది మునుపటిలాగే 2 వద్ద పనిచేస్తోంది. 3 అదే 4 కమాండ్‌ను మళ్లీ నడిపి ప్రయత్నించండి.ఇది solstone యాప్‌ను ఇన్‌స్టాల్ చేసి tmux కోసం solstone‌ను అందులోకి తరలిస్తుంది. తర్వాత tmux కోసం solstone‌ను తీసివేస్తుంది. పంపడానికి వేచి ఉన్నది solstone యాప్ ద్వారా మీ జర్నల్‌కు చేరుతుంది. పంపలేనిది ఈ కంప్యూటర్‌లోనే ఉంటుంది.ఇది tmux కోసం solstone‌ను solstone యాప్‌లోకి తరలించి, ఆపై tmux కోసం solstone‌ను తీసివేస్తుంది. పంపడానికి వేచి ఉన్నది solstone యాప్ ద్వారా మీ జర్నల్‌కు చేరుతుంది. పంపలేనిది ఈ కంప్యూటర్‌లోనే ఉంటుంది. solstone యాప్ ఇంకా పెయిర్ కాకపోతే, tmux కోసం solstone వాడే జర్నల్‌తో అది పెయిర్ అవుతుంది.ఈ రిలీజ్‌తో ఇన్‌స్టాల్ అయిన జర్నల్ ప్రోగ్రామ్‌ను ధృవీకరించడం సాధ్యం కాదు. ప్రస్తుత ఇన్‌స్టాలేషన్‌ను ధృవీకరించడానికి, దాని ఇన్‌స్టాల్ రిసీప్ట్‌లోని ప్రిఫిక్స్, పాత్ర, జర్నల్ వెర్షన్‌తో 1 నుంచి జర్నల్ ఇన్‌స్టాలర్‌ను వాడండి.ఈ రిలీజ్‌కు 1 ప్యాకేజీ ఫైల్ జాబితా లేదు.ఈ రిలీజ్‌లోని 1 ప్యాకేజీ ఫైళ్ల జాబితాను వాడలేం.tmux ఆర్టిఫ్యాక్ట్ digest చెల్లదుtmux ఆర్టిఫ్యాక్ట్ ఎంట్రీలో 1 లేదుtmux ఆర్టిఫ్యాక్ట్‌ల అర్రే చెల్లదుtmux చెక్‌సమ్ మానిఫెస్ట్tmux చెక్‌సమ్ మానిఫెస్ట్ చెల్లదు (1)tmux చెక్‌సమ్ మానిఫెస్ట్‌లో 1 లేదుtmux చెక్‌సమ్ సంతకంtmux ఎగ్జిక్యూటబుల్ digest చెల్లదుtmux ఎగ్జిక్యూటబుల్ గుర్తింపు ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుtmux స్థానిక గుర్తింపు ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుtmux ఎంచుకున్న ఆర్టిఫ్యాక్ట్ digest సంతకం చేసిన చెక్‌సమ్‌లతో సరిపోలేదుtmux ఎంచుకున్న ఫైల్ పేరు దాని ప్రొడ్యూసర్ మార్గంతో సరిపోలేదుtmux ఎంచుకున్న మార్గం చెల్లదు  - tmux: solstoneలో tmux ఇంటిగ్రేషన్ (పాత్ర: tmux, వెర్షన్: 1)
tmux సోర్స్ కమిట్ చెల్లదుtmux టార్గెట్ ఆర్టిఫ్యాక్ట్ ఎంచుకున్న ప్లాట్‌ఫామ్ ఎంట్రీతో సరిపోలేదుtmux టార్గెట్ మానిఫెస్ట్tmux టార్గెట్ మానిఫెస్ట్‌లో ఎంచుకున్న ఆర్టిఫ్యాక్ట్‌ల నకలు ఉందిtmux టార్గెట్ మానిఫెస్ట్ digest సంతకం చేసిన చెక్‌సమ్‌లతో సరిపోలేదుtmux టార్గెట్ మానిఫెస్ట్ చెల్లదు (1)tmux టార్గెట్ మానిఫెస్ట్‌లో 1 లేదుtmux టార్గెట్ మానిఫెస్ట్‌లో ఎంచుకున్న ఆర్టిఫ్యాక్ట్ లేదుtmux టార్గెట్ మానిఫెస్ట్‌లోని 1 విలువకు మద్దతు లేదుఈ కంప్యూటర్‌లో solstone యాప్‌ను చేర్చడానికి, నడపండి:సెటప్ పూర్తి చేయడానికి మీ జర్నల్ చిరునామా చివర 1 జోడించి తెరవండి. సాధారణంగా తెరవాల్సిన లింక్ 2.మీ సిస్టమ్ అప్‌డేటర్ ద్వారా అప్‌డేట్‌లు పొందడానికి, solstone రిపోజిటరీని చేర్చండి: 1ట్రీ రిసీప్ట్ డైరెక్టరీ 1 రాయదగినది కాదు1 కోసం ట్రీ రిసీప్ట్‌లో సురక్షితం కాని ఎగ్జిక్యూటబుల్ పాత్ ఉంది1 కోసం ట్రీ రిసీప్ట్‌లో సురక్షితం కాని టార్గెట్ ఉంది1 కోసం ట్రీ రిసీప్ట్ ఇన్‌స్టాల్ స్థితితో సరిపోలేదు1 కోసం ట్రీ రిసీప్ట్ సేవ పాలసీ చెల్లదు1 కోసం ట్రీ రిసీప్ట్ అసంపూర్ణం1 కోసం ట్రీ రిసీప్ట్‌లో సేవ పాలసీ లేదు1 ట్రీ రిసీప్ట్‌లో నిర్వహించే పరిధికి బయట ఉన్న పాత్‌లు ఉన్నాయిట్రీ రిసీప్ట్ పాత్ చదవగలిగే సాధారణ ఫైల్ కాదుట్రీ రిసీప్ట్ పాత్ 1 సాధారణ ఫైల్ కాదు1 కోసం ట్రీ స్థితి ఇన్‌స్టాల్‌కు ముందు మారింది1 కోసం ట్రీ స్థితికి యాజమాన్య రిసీప్ట్ లేదు1 కోసం ట్రీ స్థితి అసంపూర్ణంకాన్ఫిగర్ కాని ప్యాకేజీ 1 వేచి ఉన్న ఇన్‌స్టాల్‌తో సరిపోలేదుకాన్ఫిగర్ కాని 1 ప్యాకేజీకి సరిపోలే పెండింగ్ ఇన్‌స్టాలేషన్ లేదు. 2తో స్థితిని పరిశీలించండిఅన్‌ఇన్‌స్టాల్ పూర్తయింది.1 కోసం అన్‌ఇన్‌స్టాల్ హ్యాండ్లర్ విఫలమైంది1 కోసం అన్‌ఇన్‌స్టాల్ హ్యాండ్లర్ లేదుతెలియని ఆర్గ్యుమెంట్: 1తెలియని మార్గం: 1గుర్తుపట్టని కాంపోనెంట్: 1గుర్తుపట్టని mac కాంపోనెంట్: 1డెస్క్‌టాప్ యాప్‌కు ఈ ఆర్కిటెక్చర్‌పై మద్దతు లేదు: 1tmux కోసం ఆర్కిటెక్చర్‌కు మద్దతు లేదు: 11 కు మద్దతు లేదు: 2URL స్కీమ్‌కు మద్దతు లేదు: 1అప్‌గ్రేడ్ పూర్తయింది.URL లో నిషేధించిన ఫ్రాగ్మెంట్ ఉంది: 1URL లో నిషేధించిన యూజర్‌ఇన్ఫో ఉంది: 1ఈ షెల్‌లో యాప్‌లను వాడటానికి: 13 కోసం 2 వేరియంట్ 1 మానిఫెస్ట్‌లో లేదుతీసివేయడానికి ముందు జర్నల్ ఇన్‌స్టాల్‌ను ధృవీకరించండి.కనబడలేదుకనబడలేదు1ను ఉంచాల్సిన చోటికి తరలించలేకపోయిందిఈ ఇన్‌స్టాలర్ నమోదు లేకుండా, కాబట్టి ఈ ఇన్‌స్టాలర్ దాన్ని మార్చదు. ఏమీ మార్చబడలేదు.మీ జర్నల్, solstone యాప్ వాటంతట అవే అప్‌డేట్ అవుతాయి. రోజుకు ఒకసారి కొత్త వెర్షన్ కోసం తనిఖీ చేసి దాన్ని నేపథ్యంలో ఇన్‌స్టాల్ చేస్తాయి. మీ జర్నల్ దానంతట అదే రీస్టార్ట్ కాదు. జర్నల్‌ను మళ్లీ ప్రారంభించినప్పుడు కొత్త వెర్షన్ నడుస్తుంది. దీన్ని ఆఫ్ చేయడానికి: 1మీ జర్నల్ ఇక ఈ ఇన్‌స్టాలర్‌తో, ఉన్న చోటి నుండే అప్‌డేట్ అవుతుంది: 1మీ జర్నల్ దానంతట అదే అప్‌డేట్ అవుతుంది. రోజుకు ఒకసారి కొత్త వెర్షన్ కోసం తనిఖీ చేసి దాన్ని నేపథ్యంలో ఇన్‌స్టాల్ చేస్తుంది. జర్నల్‌ను మళ్లీ ప్రారంభించినప్పుడు కొత్త వెర్షన్ నడుస్తుంది. దీన్ని ఆఫ్ చేయడానికి: 11. మీ జర్నల్ ఉన్న చోటే, 2 వద్ద, అప్‌డేట్ అయింది. కానీ ఈ ఇన్‌స్టాలర్ దాని నిర్వహణను చేపట్టలేదు. పైన చూపిన సమస్య పరిష్కారమైన తర్వాత అదే 3 కమాండ్‌ను మళ్లీ నడపండి.మీ ప్యాకేజీ మేనేజర్
SOLSTONE_PACK_te
}
_sol_load_th() {
    _sol_pack_load <<'SOLSTONE_PACK_th'
  1) ทุกส่วนที่มีให้ติดตั้ง (journal, desktop)
  1) ทุกส่วนที่มีให้ติดตั้ง (journal, desktop, tmux)
  1) แอป journal และแอป solstone
  2) เฉพาะแอป journal
  2) เฉพาะ journal
  3) เฉพาะ desktop
  3) เฉพาะแอป solstone
  3) เฉพาะแอป solstone (รวมเทอร์มินัล ทั้งแบบมีและไม่มีเดสก์ท็อป)
  4) เฉพาะ tmux
ต้องมีโฮมไดเรกทอรีเพื่อรันตัวติดตั้งติดตั้ง journal ไว้แล้ว 1 ดูวิธีใช้ที่ 2ติดตั้ง journal จากแพ็กเกจ 1 หรือ 2 ไว้แล้ว 3 หากต้องการถอนด้วยตัวติดตั้งนี้ ให้รันตัวติดตั้งพร้อม 4 เพื่อบันทึกการติดตั้งก่อน แล้วจึงถอนการติดตั้งติดตั้ง journal จากแพ็กเกจ 1 หรือ 2 ไว้แล้ว 3 หากต้องการอัปเดตด้วยตัวติดตั้งนี้ ให้รันพร้อม 4 แทนติดตั้ง journal ไว้แล้วที่ 1 2ติดตั้ง journal ไว้แล้วที่ 1 2 หากต้องการติดตั้ง journal นั้นให้เสร็จหรืออัปเดต ให้รัน: 3มีแพ็กเกจ journal ติดตั้งอยู่บนเครื่องนี้ด้วยหลังตั้งค่า ให้เปิด 12 แล้วเลือก "จับคู่อุปกรณ์" เพื่อสร้างลิงก์จับคู่หลังตั้งค่า ให้รัน 1 2 แล้วเลือก "จับคู่อุปกรณ์" เพื่อสร้างลิงก์จับคู่หลังตั้งค่า ให้รัน 1 2 บนเครื่องนี้ เปิดลิงก์บนอีกเครื่องภายใน 1 นาที แล้วเลือก "จับคู่อุปกรณ์" เพื่อสร้างลิงก์จับคู่ติดตั้งส่วนประกอบที่เลือกทั้งหมดสำเร็จแล้วทิ้งหลักฐานการติดตั้งแพ็กเกจเปล่าไว้ที่ 1
การติดตั้ง journal ที่มีอยู่ใช้การเตรียมระบบ journal ระดับล่าง ให้อัปเดตด้วย 1 21 2 และ 3 ไม่มีการเปลี่ยนแปลงใด ๆ วิธีแก้: 4 แล้วรันตัวติดตั้งอีกครั้งการติดตั้งแพลตฟอร์มอีกรายการถือล็อกของโครงสร้างไดเรกทอรีอยู่ที่ 1พบ 1 ระหว่างการติดตั้ง ไม่มีการแทนที่รายการใดแพลตฟอร์ม solstone ไม่รองรับสถาปัตยกรรม 1ส่วนประกอบสำหรับ mac ที่มีให้ติดตั้ง: แอป journal และแอป solstoneไม่รองรับเวอร์ชันข้อตกลงการเตรียมระบบเริ่มต้น 1 (ต้องเป็น >= 2)ไม่รองรับรุ่นการเตรียมระบบเริ่มต้น 1 (ต้องเป็น >= 2)ใช้ 1 ร่วมกับ 2 หรือ 3 ไม่ได้1 ต้องไม่มีอักขระควบคุมติดตั้ง journal และ cli พร้อมกันไม่ได้ (ต้นทางไม่ชัดเจน)เลือกสิ่งที่จะติดตั้งด้วย 1 2, 3, 4, 5 หรือ 6 ตัวอย่างเช่น: 7เลือกสิ่งที่จะติดตั้งด้วย 1 2, 3, 4 หรือ 5 ตัวอย่างเช่น: 6เลือก 1 หรือ 2ทั้งช่องทางติดตั้งตามโครงสร้างไดเรกทอรีและช่องทางติดตั้งแบบแพ็กเกจอ้างสิทธิ์ในส่วนประกอบ 1ยังไม่ได้ติดตั้งส่วนประกอบ 1 การอัปเกรดจะไม่ติดตั้งรายการใหม่แพ็กเกจเป็นเจ้าของส่วนประกอบ 1การติดตั้งตามโครงสร้างไดเรกทอรีเป็นเจ้าของส่วนประกอบ 11 มีไวยากรณ์เชลล์หรือพาธที่ไม่รองรับเผยแพร่ตัวชี้รุ่นปัจจุบันของ 1 แบบอะตอมมิกไม่ได้เผยแพร่ตัวชี้สาธารณะของ 1 แบบอะตอมมิกไม่ได้เผยแพร่หลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีแบบอะตอมมิกไม่ได้สร้างไดเรกทอรีเตรียมไฟล์ที่มีการป้องกันใน 1 ไม่ได้สร้างปลายทางของส่วนประกอบ 1 ไม่ได้สร้างไดเรกทอรีไฟล์ไบนารีสาธารณะ 1 ไม่ได้สร้างพื้นที่ทำงานของตัวติดตั้งไม่ได้สร้างไดเรกทอรีหลักฐานของการติดตั้งตามโครงสร้างไดเรกทอรี 1 ไม่ได้ถอดดิสก์อิมเมจ 1 ที่ยืนยันแล้วไม่ได้ละทิ้งหลักฐานการถอนการติดตั้งตามโครงสร้างไดเรกทอรีที่ว่างเปล่าไม่ได้ดาวน์โหลดและยืนยัน 1 ไม่ได้ ตรวจสอบการเชื่อมต่อหรือ 2 แล้วลองอีกครั้งดาวน์โหลดจาก 1 ไม่ได้ ตรวจสอบข้อผิดพลาดด้านบนแล้วลองอีกครั้งแตกไฟล์ 1 ไปยังปลายทางที่ระบุด้วยเนื้อหาไม่ได้แตกไฟล์เก็บถาวร 1 ที่ยืนยันแล้วไม่ได้ติดตั้ง 1 ใน 2 ไม่ได้เก็บสำเนาหลักฐานการติดตั้งก่อนรับช่วงการจัดการ journal ไม่ได้ ไม่มีการเปลี่ยนแปลงใด ๆทำให้ 1 เป็นไฟล์ปฏิบัติการไม่ได้ทำให้ตัวจัดการการติดตั้ง 1 เป็นไฟล์ปฏิบัติการไม่ได้ทำให้ตัวจัดการการถอนการติดตั้ง 1 เป็นไฟล์ปฏิบัติการไม่ได้เมานต์ดิสก์อิมเมจ 1 ที่ดาวน์โหลดมาไม่ได้เตรียมจุดเมานต์สำหรับ 1 ไม่ได้เตรียมรันไทม์ของตัวติดตั้งไม่ได้เก็บรักษาส่วนของหลักฐานการติดตั้งแพ็กเกจไม่ได้เก็บรักษาส่วนของหลักฐานการติดตั้งแพ็กเกจสำหรับ 1 ไม่ได้เก็บรักษาส่วนของหลักฐานการติดตั้งแพ็กเกจสำหรับ 1 ไม่ได้เก็บรักษาส่วนของหลักฐานสำหรับ 1 ไม่ได้เก็บรักษาส่วนที่ยังไม่เปลี่ยนของหลักฐานสำหรับ 1 ไม่ได้ป้องกันพื้นที่ทำงานของตัวติดตั้งไม่ได้เผยแพร่หลักฐานการติดตั้งแพ็กเกจไม่ได้เผยแพร่หลักฐานการถอนการติดตั้งแพ็กเกจไม่ได้เผยแพร่หลักฐานการติดตั้งแพ็กเกจที่รีเฟรชแล้วไม่ได้เผยแพร่ส่วนหัวของหลักฐานการติดตั้งแพ็กเกจไม่ได้เผยแพร่ส่วนหัวของหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีไม่ได้เผยแพร่หลักฐานการถอนการติดตั้งตามโครงสร้างไดเรกทอรีไม่ได้ค้นข้อมูลแพ็กเกจ 1 ไม่ได้ค้นข้อมูลระบุตัวของแพ็กเกจสำหรับ 1 ไม่ได้อ่าน 1 ไม่ได้อ่านข้อมูลระบุตัวของแพ็กเกจสำหรับ 1 ไม่ได้อ่านหลักฐานการติดตั้งแพ็กเกจไม่ได้อ่านไฟล์ที่แพ็กเกจ 1 ติดตั้งไว้ไม่ได้บันทึกว่าไม่พบตัวชี้ 1 ไม่ได้บันทึกพาธที่มีอยู่ 1 ไม่ได้บันทึกตัวชี้ที่มีอยู่ 1 ไม่ได้บันทึกสถานะของ 1 ไม่ได้บันทึกการติดตั้ง journal ที่รอดำเนินการไม่ได้นำหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีที่เสร็จแล้วออกไม่ได้1 และนำส่วนข้อมูลที่ส่งไม่ครบออกจาก 2 ไม่ได้นำตัวชี้ความเป็นเจ้าของ journal ออกไม่ได้นำส่วนข้อมูลที่ส่งของ journal แต่ละเวอร์ชันออกไม่ได้นำแพ็กเกจ 1 ออกไม่ได้ ตรวจสอบข้อความด้านบนนำตัวชี้รุ่นปัจจุบันของ 1 ออกไม่ได้นำบรรทัด 1 ของ journal ออกจากไฟล์เริ่มต้นเชลล์ของคุณไม่ได้นำส่วนข้อมูลที่ส่งของ 1 ออกไม่ได้นำตัวชี้สาธารณะของ 1 ออกไม่ได้เก็บสถานะของหลักฐานการติดตั้งแพ็กเกจไว้ไม่ได้เก็บสถานะของหลักฐานการติดตั้งแพ็กเกจไว้ไม่ได้เตรียมตัวชี้รุ่นปัจจุบันของ 1 ไม่ได้เตรียมสถานะสำหรับย้อนกลับตัวจัดการไม่ได้เตรียม 1 ไว้ใน 2 ไม่ได้เตรียมรันไทม์ของตัวติดตั้งไว้ไม่ได้เตรียมหลักฐานการติดตั้งส่วนประกอบของแพ็กเกจไม่ได้เตรียมหลักฐานการติดตั้งแพ็กเกจไม่ได้เตรียมการอ่านหลักฐานการติดตั้งแพ็กเกจไม่ได้เตรียมสถานะสำหรับย้อนกลับตัวชี้ไม่ได้เตรียมตัวชี้สาธารณะของ 1 ไม่ได้เตรียมหลักฐานการติดตั้งแพ็กเกจที่รีเฟรชแล้วไม่ได้เตรียมการย้อนกลับบริการสำหรับ 1 ไม่ได้เตรียมสถานะสำหรับย้อนกลับบริการไม่ได้เตรียมส่วนหัวของหลักฐานการติดตั้งแพ็กเกจไม่ได้เตรียมหลักฐานการติดตั้ง journal ที่รอดำเนินการไม่ได้เตรียมส่วนของหลักฐานสำหรับ 1 ไม่ได้เตรียมหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีไม่ได้เตรียมส่วนหัวของหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีไม่ได้เตรียมหลักฐานการถอนการติดตั้งตามโครงสร้างไดเรกทอรีไม่ได้ยืนยันไฟล์ 1 ที่ติดตั้งแล้วกับรุ่นที่ลงลายเซ็นไว้ไม่ได้ ให้ติดตั้งรุ่นที่ใหม่กว่าเขียนรันไทม์ของตัวติดตั้งไม่ได้การยืนยันด้วยวิธีเข้ารหัสลับสำหรับ 1 ไม่สำเร็จต้องใช้ 1 เพื่อติดตั้งแอปสำหรับ macมีพาธปัจจุบันของ 1 อยู่ แต่เป็นลิงก์สัญลักษณ์ที่แพลตฟอร์มไม่ได้จัดการตัวชี้รุ่นปัจจุบันของ 1 ไม่ตรงกับหลักฐานการติดตั้งค่าแฮชของไฟล์ที่ได้จากการบิลด์ desktop ไม่ถูกต้องสมาชิกของไฟล์ที่ได้จากการบิลด์ desktop ขาด 1อาร์เรย์ไฟล์ที่ได้จากการบิลด์ desktop ไม่ถูกต้องค่าแฮช Cargo.lock ของ desktop ไม่ถูกต้องไฟล์ที่ได้จากการบิลด์ desktop แบบเนทีฟไม่ตรงกับรายการแพลตฟอร์มที่เลือกข้อมูลระบุตัวของ desktop แบบเนทีฟไม่ตรงกับรายการแพลตฟอร์มที่เลือกแมนิเฟสต์ desktop แบบเนทีฟแมนิเฟสต์ desktop แบบเนทีฟมีไฟล์ที่ได้จากการบิลด์ที่เลือกซ้ำกันแมนิเฟสต์ desktop แบบเนทีฟไม่ถูกต้อง (1)แมนิเฟสต์ desktop แบบเนทีฟขาด 1แมนิเฟสต์ desktop แบบเนทีฟไม่มีไฟล์ที่ได้จากการบิลด์ที่เลือกไม่รองรับแมนิเฟสต์ desktop แบบเนทีฟ 1ลายเซ็นของ desktop แบบเนทีฟชื่อไฟล์ desktop ที่เลือกไม่ตรงกับช่องทางของตัวสร้างช่องทาง desktop ที่เลือกไม่ถูกต้อง  - desktop: solstone Desktop (บทบาท: desktop, เวอร์ชัน: 1)
คอมมิตต้นทางของ desktop ไม่ถูกต้องดิสก์อิมเมจ 1solstone อัปเดตไปข้างหน้าเท่านั้น (1 เก่ากว่า 2) ไม่มีการเปลี่ยนแปลงใด ๆ หากคุณใส่ 3 ให้รันตัวติดตั้งอีกครั้งโดยไม่ใส่แฟล็กนั้นเพื่อติดตั้งรุ่นที่เผยแพร่ล่าสุดการดาวน์โหลดดาวน์โหลด 1 ไม่สำเร็จ ตรวจสอบข้อผิดพลาดด้านบนแล้วลองอีกครั้งกำลังดาวน์โหลด 1ต้องใช้ 1 เพื่อเทียบเวอร์ชันแพ็กเกจ Debianต้องใช้ 1 เพื่อตรวจว่าแพ็กเกจใดเป็นเจ้าของไฟล์ปฏิบัติการของ 1 ไม่ตรงกับหลักฐานการติดตั้งตัวติดตั้งนี้ไม่ได้เป็นเจ้าของไฟล์ปฏิบัติการของ 1ไม่พบไฟล์ปฏิบัติการ 1 ในโครงสร้างไดเรกทอรีที่แตกไฟล์แล้วควรพบชุดไฟล์แอปพลิเคชันที่ 1ดาวน์โหลด 1 ไม่สำเร็จต้องมีไดเรกทอรีรากแพ็กเกจจำลองเพื่อตั้งค่า journal1 จากแพ็กเกจ 2 ไม่ตรงกับรุ่นที่เผยแพร่ที่ลงนามไว้ตั้งค่าให้เสร็จ: 1 2ตั้งค่าให้เสร็จ: 12ตั้งค่าให้เสร็จในเบราว์เซอร์ที่เพิ่งเปิดขึ้นมา หากปิดไปแล้ว ให้รัน: 1 2จากอีกเครื่องหนึ่ง ให้ส่งต่อพอร์ตของ journal ผ่าน 1:ไม่พบ 1 จากแพ็กเกจ 2 หรือรายการนั้นไม่ใช่ไฟล์ปกติติดตั้งแพ็กเกจ 1 ไม่ได้ ตรวจสอบข้อความด้านบนอนุญาตให้ใช้สคีม 1 กับโฮสต์ลูปแบ็กเท่านั้น: 2สถานะ 1 2 จาก 3สถานะ 1 2 ระหว่างดาวน์โหลด 3โฮสต์ 1 ที่ไม่ได้รับอนุมัติ: 2จงใจให้เกิดข้อผิดพลาดก่อนเผยแพร่ตัวชี้รุ่นปัจจุบันจงใจขัดจังหวะการถอนการติดตั้งตามโครงสร้างไดเรกทอรีติดตั้งเสร็จแล้วไดเรกทอรีติดตั้ง: 1ตัวจัดการติดตั้งทำงานไม่สำเร็จสำหรับ 1ไม่พบตัวจัดการติดตั้งสำหรับ 1หลักฐานการติดตั้งของ 1 ระบุบทบาทไม่ถูกต้องหลักฐานการติดตั้งของ 1 มีรูปแบบไม่ถูกต้องหลักฐานการติดตั้งระบุความเป็นเจ้าของ 1 ซ้ำหลักฐานการติดตั้งไม่ใช่ไฟล์ปกติที่อ่านได้การติดตั้งถูกขัดจังหวะ ไม่มีการแทนที่แอปเดิมการติดตั้งถูกขัดจังหวะ ให้เก็บไฟล์ที่ติดตั้งแล้วและหลักฐานการติดตั้งไว้ก่อนลองอีกครั้งการติดตั้งถูกขัดจังหวะมีไฟล์ที่ติดตั้งแล้ว แต่ไม่มีหลักฐานความเป็นเจ้าของบทบาท 1 เป็นเจ้าของแพ็กเกจ journal ที่ติดตั้งแล้วแพ็กเกจ 1 ที่ติดตั้งแล้วไม่มีหลักฐานการติดตั้งเฉพาะของแพ็กเกจนั้นแพ็กเกจ 1 ที่ติดตั้งแล้วไม่ตรงกับหลักฐานการติดตั้งที่ต้องการแพ็กเกจ 1 ที่ติดตั้งแล้วไม่ตรงกับหลักฐานของส่วนข้อมูลที่ส่งหลักฐานการติดตั้งของแพ็กเกจ 1 ที่ติดตั้งแล้วระบุขั้นตอนไม่ถูกต้องแพ็กเกจ 1 ที่ติดตั้งแล้วไม่มีหลักฐานความเป็นเจ้าของแพ็กเกจ 1 ที่ติดตั้งแล้วใช้สถาปัตยกรรม 2 ซึ่งต่างจากที่คาดไว้ข้อมูลระบุตัวแพ็กเกจที่ติดตั้งแล้วไม่ตรงกับตัวเลือก 1แพ็กเกจ 1 ที่ติดตั้งแล้วเป็นเวอร์ชัน 2 ซึ่งใหม่กว่าตัวเลือก 3การติดตั้ง 1 ไม่มีหลักฐานจากแพลตฟอร์ม ให้เก็บไฟล์ที่ติดตั้งไว้ ยืนยันไม่ได้ว่าแพลตฟอร์มเป็นเจ้าของสำหรับการอัปเดตนี้ ยืนยันตัวตรวจสอบการอัปเดต 1 ที่ติดตั้งไว้ไม่ได้การเลือกส่วนประกอบ "1" ไม่ถูกต้องการเลือกส่วนประกอบ "1" ไม่ถูกต้อง (หากต้องการข้ามเมนู ให้รัน: 2 ตัวเลือก: 3)ต้นทางของตัวติดตั้งไม่ถูกต้อง: 1ต้นทางลูปแบ็กไม่ถูกต้อง: 1เวอร์ชันแพลตฟอร์มไม่ถูกต้อง: 1ช่องทางเผยแพร่ไม่ถูกต้อง: 1ติดตั้ง 1 ไว้แล้ว การอัปเดตจะทำภายในแอป1 ไม่ใช่ไดเรกทอรีแอปพลิเคชันที่ใช้ได้"1" ไม่อยู่ในตัวเลือก
เขียนไปยัง 1 ไม่ได้ ให้ดาวน์โหลดแอปแล้วย้ายไปที่นั่นด้วย 2จำเป็นเพื่อกันไม่ให้การติดตั้งสองรายการทำงานพร้อมกันจำเป็นเพื่อตรวจสอบการดาวน์โหลดแต่ละรายการจำเป็นเพื่อแตกไฟล์ที่ดาวน์โหลดแต่ละรายการไม่ได้ติดตั้งจาก 1อ่านตัวชี้รุ่นปัจจุบันไม่ได้ตัวชี้รุ่นปัจจุบันชี้ออกนอกโครงสร้างไดเรกทอรีของการติดตั้งเองหลักฐานการติดตั้งไม่มีบันทึกการยืนยันลายเซ็นหลักฐานการติดตั้งใช้สคีมาที่ไม่รองรับหลักฐานการติดตั้งไม่มี 1 ที่ระบุได้เพียงรายการเดียวหลักฐานการติดตั้งไม่ใช่ไฟล์ที่อ่านได้หลักฐานการติดตั้งไม่ใช่ของการติดตั้งตามโครงสร้างไดเรกทอรีหลักฐานการติดตั้งมีขนาดใหญ่เกินไปหลักฐานการติดตั้งระบุเวอร์ชันไม่ถูกต้องหลักฐานการติดตั้งระบุบทบาทหรือสถานะการตั้งค่าที่ไม่รองรับหลักฐานการติดตั้งไม่ได้ระบุช่องทางเผยแพร่คำสั่ง journal ไม่รายงานเวอร์ชันที่ระบุในหลักฐานการติดตั้งไม่พบคำสั่ง journalไม่พบไดเรกทอรีเวอร์ชันหรือตัวชี้รุ่นปัจจุบันไฟล์เช็กซัมประกอบของ journalไฟล์เช็กซัมประกอบของ journal ไม่ตรงกับรายการแพลตฟอร์มที่เลือกไฟล์เช็กซัมประกอบของ journal ไม่ถูกต้อง (1)ไฟล์เช็กซัมประกอบของ journal ขาดไฟล์ที่จำเป็น 1ถอนการติดตั้ง journal แบบหมดจดไม่สำเร็จคำสั่ง journal ไม่ตรงกับโครงสร้างไดเรกทอรีที่ตนเป็นเจ้าของตัวติดตั้งนี้ไม่ได้เป็นเจ้าของตัวชี้รุ่นปัจจุบันของ journalอ่านตัวชี้รุ่นปัจจุบันของ journal ไม่ได้ตัวชี้รุ่นปัจจุบันของ journal ชี้ออกนอกโครงสร้างไดเรกทอรีที่ตนเป็นเจ้าของไม่พบเป้าหมายปัจจุบันของ journalหลักฐานการติดตั้ง journal ไม่ตรงกับสถานะการติดตั้งติดตั้ง journal ไม่เสร็จ ดูผลลัพธ์ด้านบนตัวเปิด journal ไม่ตรงกับสถานะการติดตั้งเวอร์ชันของตัวเปิด journal ไม่ตรงกับหลักฐานการติดตั้งรุ่นขั้นต่ำสำหรับการเตรียมระบบ journal ไม่ถูกต้องผังไฟล์เนทีฟของ journal ไม่ตรงกับรายการแพลตฟอร์มที่เลือกข้อมูลระบุตัวของ journal แบบเนทีฟไม่ตรงกับรายการแพลตฟอร์มที่เลือกแมนิเฟสต์ journal แบบเนทีฟแมนิเฟสต์ journal แบบเนทีฟไม่ถูกต้อง (1)แมนิเฟสต์ journal แบบเนทีฟขาด 1แมนิเฟสต์ journal แบบเนทีฟขาดไฟล์ที่จำเป็น 1ลายเซ็นของ journal แบบเนทีฟส่วนข้อมูลที่ส่งของ journal มีลิงก์สัญลักษณ์ที่ไม่รองรับคอมมิตของรุ่น journal ที่เผยแพร่ไม่ถูกต้องฟิลด์ 1 ของรุ่น journal ที่เผยแพร่ไม่ตรงกับรายการแพลตฟอร์มที่เลือกข้อมูลระบุตัวของรุ่น journal ที่เผยแพร่ไม่ตรงกับรายการแพลตฟอร์มที่เลือกค่าแฮชของไฟล์ล็อกรุ่น journal ที่เผยแพร่ไม่ถูกต้องเมทาดาทาของรุ่น journal ที่เผยแพร่เมทาดาทาของรุ่น journal ที่เผยแพร่ไม่ถูกต้อง (1)ชื่อไฟล์ journal ที่เลือกไม่ตรงกับช่องทางของตัวสร้างช่องทาง journal ที่เลือกไม่ถูกต้องตั้งค่า journal ไม่เสร็จ ดูผลลัพธ์ด้านบน เมื่อแก้ปัญหาแล้ว ให้รันคำสั่ง 1 เดิมอีกครั้ง หากติดตั้งโมเดลไม่เสร็จ ให้รัน 2 3 ก่อน  - journal: solstone Journal (บทบาท: journal/cli, เวอร์ชัน: 1)
journal ของคุณจะเปิดในเบราว์เซอร์ หากต้องการติดตั้งไลบรารีเดสก์ท็อปเพื่อให้ journal เปิดในหน้าต่างของตัวเอง ให้รัน 1journal ของคุณจะเปิดในเบราว์เซอร์ หากต้องการใช้หน้าต่าง journal บนเครื่องนี้ ให้ติดตั้งแพ็กเกจระบบ solstone desktop พร้อมโปรไฟล์ AppArmor ของแพ็กเกจเวอร์ชันล่าสุดของแพลตฟอร์มไม่ถูกต้องการตอบกลับสำหรับเวอร์ชันล่าสุดมีรูปแบบไม่ถูกต้องmacos ไม่ยอมรับ 1 ที่ดาวน์โหลดมาmacos ไม่ยอมรับดิสก์อิมเมจ 1 ที่ดาวน์โหลดมาmacos ไม่ยอมรับ 1 ที่ติดตั้งไว้ระบุเวอร์ชัน macos ไม่ได้ไม่รองรับ macos เวอร์ชัน 1พิกัดในแค็ตตาล็อกของแมนิเฟสต์ไม่ตรงกับพิกัดที่ขอ1 ของแมนิเฟสต์มีจำนวนหลักเกินกำหนด1 ของแมนิเฟสต์ไม่ถูกต้องแมนิเฟสต์มีคีย์ซ้ำ (1)แมนิเฟสต์ขาดฟิลด์ที่จำเป็น 1ช่องทางในแมนิเฟสต์ไม่ตรงกับช่องทางที่ขอช่องทางในแมนิเฟสต์ไม่ถูกต้องรุ่นต่ำสุดของตัวติดตั้งที่ระบุในแมนิเฟสต์ไม่ถูกต้องรหัสคีย์แพลตฟอร์มในแมนิเฟสต์ไม่ตรงกับค่าที่ตรึงไว้ในตัวติดตั้งรหัสคีย์แพลตฟอร์มในแมนิเฟสต์ไม่ถูกต้องเวอร์ชันแพลตฟอร์มในแมนิเฟสต์ไม่ตรงกับพิกัดที่ขอเวอร์ชันแพลตฟอร์มในแมนิเฟสต์ไม่ถูกต้องเวอร์ชันโปรโตคอลของแมนิเฟสต์ต้องเป็น 1ตัวแยกวิเคราะห์ตามรายการที่อนุญาตในสคีมา RFC 8785 ปฏิเสธแมนิเฟสต์ (1)แมนิเฟสต์ต้องใช้ตัวติดตั้งรุ่น 1 ขึ้นไป (ตัวติดตั้งปัจจุบันคือรุ่น 2)1 ใช้งานไม่ได้ระหว่างการยืนยัน ให้รันตัวติดตั้งอีกครั้งย้าย solstone สำหรับ tmux เข้าแอป solstone ไหม? ตอบ 1 หรือ 2: ได้รับการเปลี่ยนเส้นทางหลายทอดหรือรหัสอื่นที่ไม่ใช่ 200 (1) จาก 21 ของแหล่งรับรองเนทีฟ "2" ไม่ตรงกับค่าที่ตรึงไว้ "3:4" สำหรับส่วนประกอบ desktop1 ของแหล่งรับรองเนทีฟ "2" ไม่ตรงกับค่าที่ตรึงไว้ "3" สำหรับส่วนประกอบ 4ต้องระบุค่าให้ 1ต้องระบุค่าให้ 1 ดู 21 ต้องใช้พาธไดเรกทอรีแบบสัมบูรณ์1 2 ต้องใช้ 3 แต่ไม่พบ ไม่มีการเปลี่ยนแปลงใด ๆ วิธีแก้คือเว้น 4 ไว้ แล้วตัวติดตั้งจะใช้ช่องทางตามโครงสร้างไดเรกทอรีที่เป็นค่าเริ่มต้นไม่พบต่อไปให้เปิด solstone จากเมนูแอป แท็บ journal จะค้นหา journal บนเครื่องนี้ หรือรับลิงก์จับคู่จาก journal บนอีกเครื่องยังไม่ได้เลือกส่วนประกอบยังไม่ได้เลือกส่วนประกอบ (หากต้องการข้ามเมนู ให้รัน: 1 ตัวเลือก: 2)ไม่พบส่วนประกอบที่ติดตั้งไว้สำหรับอัปเกรด1ทั้ง 2 และ 31 ไม่มีการนำอะไรออกจาก journal ของคุณ 2 คำสั่ง 3 เดิมอีกครั้ง แล้วระบบจะติดตั้ง journal ให้เสร็จข้อสังเกต: 1ข้อสังเกต: ติดตั้ง 1 แล้ว แต่ดิสก์อิมเมจยังเมานต์อยู่บนเครื่องนี้ แอป solstone จะยังไม่รับข้อมูลหน้าจอ เสียง หรือกิจกรรมบนเดสก์ท็อปของคุณ จนกว่าคุณจะเปิดแหล่งข้อมูลเหล่านี้ในแอปเมื่อแก้ปัญหาข้างต้นแล้ว ให้รันเมื่อแก้ปัญหาข้างต้นแล้ว ให้รันต้องมีสักตัวเพื่อดาวน์โหลด solstoneแพลตฟอร์ม solstone ไม่รองรับระบบปฏิบัติการ 1หรือเปิด solstone จากเมนูแอป แท็บ journal จะค้นหา journal ของคุณ แล้วกดครั้งเดียวเพื่อเชื่อมต่อต้นทางไม่ได้รับอนุมัติ: 1ต้องอนุมัติคำสั่งจัดการแพ็กเกจก่อนจึงจะรันได้ใช้แผนสำหรับคำสั่งจัดการแพ็กเกจไม่ได้คำสั่งจัดการแพ็กเกจไม่ได้รับอนุมัติฐานข้อมูลแพ็กเกจไม่ยืนยันหลักฐานของส่วนข้อมูลที่ส่งสำหรับ 1ข้อมูลระบุตัวในฐานข้อมูลแพ็กเกจของ 1 ไม่ตรงกับหลักฐานการติดตั้งโปรแกรมช่วยจัดการแพ็กเกจวางแผนการดำเนินการกับแพ็กเกจ 1 ไม่สำเร็จการส่ง PING ถึงโปรแกรมช่วยจัดการแพ็กเกจไม่สำเร็จไม่พบสคริปต์ของโปรแกรมช่วยจัดการแพ็กเกจที่ 1ข้อมูลระบุตัวแพ็กเกจของ 1 มีรูปแบบไม่ถูกต้องการจัดการแพ็กเกจต้องใช้สิทธิ์ 1 ให้รัน 2 แล้วลองอีกครั้ง หรือใช้ช่องทางตามโครงสร้างไดเรกทอรีการจัดการแพ็กเกจต้องใช้ 1 ให้ติดตั้งเครื่องมือนี้หรือใช้ช่องทางตามโครงสร้างไดเรกทอรีตัวเปิด journal ที่แพ็กเกจเป็นเจ้าของใช้งานไม่ได้ตัวเปิด 1 ที่แพ็กเกจเป็นเจ้าของใช้งานไม่ได้การค้นข้อมูลแพ็กเกจส่งคืนสถานะที่ไม่รองรับการค้นข้อมูลแพ็กเกจส่งคืนข้อมูลการไม่พบที่มีรูปแบบไม่ถูกต้องการค้นข้อมูลแพ็กเกจส่งคืนข้อมูลระบุตัวที่มีรูปแบบไม่ถูกต้องการค้นข้อมูลแพ็กเกจส่งคืนผลลัพธ์ที่มีรูปแบบไม่ถูกต้องหลักฐานการติดตั้งแพ็กเกจของ 1 ไม่ตรงกับช่องทางของโฮสต์นี้หลักฐานการติดตั้งแพ็กเกจของ 1 มีรูปแบบไม่ถูกต้องฐานข้อมูลแพ็กเกจไม่ยืนยันหลักฐานการติดตั้งแพ็กเกจของ 1หลักฐานการติดตั้งแพ็กเกจไม่ใช่ไฟล์ปกติที่อ่านได้แพ็กเกจ 1 ยังติดตั้งอยู่ช่องทางติดตั้งแบบแพ็กเกจต้องใช้ 1 ให้ติดตั้งเครื่องมือนี้หรือใช้ช่องทางตามโครงสร้างไดเรกทอรีสถานะแพ็กเกจของ 1 ไม่มีหลักฐานความเป็นเจ้าของต้องตรวจสถานะแพ็กเกจของ 1 ด้วย 2ตัวติดตั้งนี้ไม่ได้เป็นเจ้าของไดเรกทอรีส่วนข้อมูลที่ส่งของ 1แค็ตตาล็อกแพลตฟอร์มลายเซ็นของแพลตฟอร์มดูตัวอย่างเสร็จแล้ว ไม่มีการเปลี่ยนแปลงดูตัวอย่างเสร็จแล้ว ไม่มีการเปลี่ยนแปลงต้นทางของตัวติดตั้งสำหรับใช้งานจริงต้องเป็น 1มีพาธสาธารณะ 1 อยู่ แต่เป็นลิงก์สัญลักษณ์ที่แพลตฟอร์มไม่ได้จัดการตัวชี้สาธารณะของ 1 ไม่ตรงกับหลักฐานการติดตั้ง1 การกู้คืนยังไม่สมบูรณ์ ให้เก็บส่วนข้อมูลที่ส่งและหลักฐานการติดตั้งไว้เพื่อตรวจสอบการตอบกลับที่เปลี่ยนเส้นทางจาก 1 ไม่มีส่วนหัว Locationไม่อนุญาตให้เปลี่ยนสคีมหรือส่วนระบุปลายทางเมื่อเปลี่ยนเส้นทางแทนที่ 1 และ 2 ด้วยข้อมูลเข้าสู่ระบบ 3 และที่อยู่ของเครื่องนี้ แล้วเปิดเทอร์มินัลนั้นค้างไว้ พอร์ตที่สองช่วยให้เอเจนต์บนเครื่องนี้เชื่อมต่อจนเสร็จจากเบราว์เซอร์บนอีกเครื่องแทนที่ 1 และ 2 ด้วยข้อมูลเข้าสู่ระบบ 3 และที่อยู่ของเครื่องนี้ เปิดเทอร์มินัลนั้นค้างไว้ แล้วเปิด 45 บนอีกเครื่อง พอร์ตที่สองช่วยให้เอเจนต์บนเครื่องนี้เชื่อมต่อจนเสร็จจากเบราว์เซอร์นั้นการตอบกลับ 1 มีขนาดเกิน 2 ไบต์ต้องใช้ 1 เพื่อตรวจว่าแพ็กเกจใดเป็นเจ้าของรันรันให้ผู้ที่จะใช้ solstone เป็นคนรันตัวติดตั้ง หรือระบุ 1 แล้วตั้งค่าบริการในนามของคนนั้นรันคำสั่ง 1 เดิมอีกครั้งรันคำสั่งจัดการแพ็กเกจนี้ไหม? ตอบ 1 หรือ 2แมนิเฟสต์สคีมา 1 ต้องไม่มี 1แมนิเฟสต์สคีมา 2 ขาด 1เวอร์ชันของแมนิเฟสต์สคีมา 2 ต้องเท่ากับ components.journal.versionเลือก 1-3 หรือกด 1 เพื่อติดตั้งเฉพาะแอป journal: เลือกส่วนประกอบตามหมายเลข (1-3) หรือกด 1 เพื่อติดตั้งเฉพาะ journal: เลือกส่วนประกอบตามหมายเลข (1-4) หรือกด 1 เพื่อติดตั้งเฉพาะ journal: ใช้ไฟล์ไบนารีที่เลือกเพื่อถอนบริการ 1 ไม่ได้ถอนการติดตั้งส่วนประกอบที่เลือกสำเร็จแล้วติดตั้งแอปสำหรับ mac ที่เลือกสำเร็จแล้ว เปิดแอปเหล่านั้นเพื่อตั้งค่าให้เสร็จและรับการอัปเดตการดำเนินการกับบริการ 1 ไม่สำเร็จ ดูข้อความวินิจฉัยด้านบนถอนบริการ 1 ไม่สำเร็จข้ามการตั้งค่าและเริ่มบริการ (1)1 ไม่ตรงกันสำหรับ 2 (คาดไว้ 3 ได้ 4)
solstone สำหรับ linux:

solstone สำหรับ mac:
ย้าย solstone สำหรับ tmux เข้าแอป solstone ไม่ได้ จึงปล่อยไว้ที่เดิมยังไม่ได้ย้าย solstone สำหรับ tmux ให้รันการอัปเกรดอีกครั้งภายหลังคง solstone สำหรับ tmux ไว้ เพราะไม่ได้อนุมัติให้ย้ายย้าย solstone สำหรับ tmux เข้าแอป solstone แล้ว แต่นำชุดที่ติดตั้งเดิมออกไม่ได้ยังไม่ได้ย้าย solstone สำหรับ tmux เพราะบันทึกการตั้งค่าที่จำเป็นไม่ได้ยังไม่ได้ย้าย solstone สำหรับ tmux เข้าแอป solstone หากต้องการย้าย ให้รันตัวติดตั้งนี้ด้วยบัญชีของคุณเอง โดยไม่ใช้ rootยังไม่ได้ย้าย solstone สำหรับ tmux เข้าแอป solstone เพราะเครื่องนี้ยังย้ายไม่ได้ยังไม่ได้ย้าย solstone สำหรับ tmux เข้าแอป solstone เพราะสร้าง 12 ไม่ได้solstone บน macos ต้องใช้ Apple Siliconแค็ตตาล็อกแพลตฟอร์ม solstone:
solstone ต้องใช้ macos 15 ขึ้นไปยืนยันตัวตนสำหรับ 1 ไม่สำเร็จเทอร์มินัลเป็นส่วนหนึ่งของแอป solstone ให้เลือก desktopจุดทดสอบบังคับให้การรีเฟรชแพ็กเกจทั้งระบบไม่สำเร็จตัวเลือกนั้นใช้กับการติดตั้งบน linux เท่านั้นเปิดเบราว์เซอร์ไม่ได้ ให้เปิดลิงก์ตั้งค่าด้านบนเปิดเบราว์เซอร์ไม่ได้ ให้รันคำสั่งด้านบนไม่มีแอปเดสก์ท็อปสำหรับ 11 ที่ดาวน์โหลดมามีลายเซ็นโค้ดไม่ถูกต้อง1 ที่ดาวน์โหลดมามีตัวระบุชุดแอปไม่ถูกต้อง1 ที่ดาวน์โหลดมามีทีมผู้ลงลายเซ็นไม่ถูกต้องอ่านข้อมูลระบุตัวผู้ลงลายเซ็นของ 1 ที่ดาวน์โหลดมาไม่ได้ดิสก์อิมเมจ 1 ที่ดาวน์โหลดมามีลายเซ็นไม่ถูกต้องไฟล์ที่แพ็กเกจ 1 ติดตั้งไว้ไม่ใช่ไฟล์จากรุ่นที่ลงลายเซ็นแล้ว1 ที่ติดตั้งไว้มีลายเซ็นโค้ดไม่ถูกต้อง1 ที่ติดตั้งไว้มีตัวระบุชุดแอปไม่ถูกต้อง1 ที่ติดตั้งไว้มีทีมผู้ลงลายเซ็นไม่ถูกต้องอ่านข้อมูลระบุตัวผู้ลงลายเซ็นของ 1 ที่ติดตั้งไว้ไม่ได้ระบุ journal ใน 1 ไม่ได้ ตัวติดตั้งนี้จึงไม่ได้รับช่วงการจัดการ: 2 ไม่มีการเปลี่ยนแปลงใด ๆ ดูวิธีใช้ที่ 3journal ใน 1 ใช้ช่องทาง 2 หากต้องการใช้ช่องทางเดิม ให้รันคำสั่งเดิมอีกครั้งพร้อม 3 4 ไม่มีการเปลี่ยนแปลงใด ๆjournal ใน 1 ติดตั้งเป็น 2 หากต้องการอัปเดต ให้รันคำสั่งเดิมอีกครั้งพร้อม 3 4 ไม่มีการเปลี่ยนแปลงใด ๆjournal ใน 1 ติดตั้งด้วยตัวติดตั้งของ journal เอง หากต้องการนำออกด้วยตัวติดตั้งนี้ ให้รันพร้อม 2 เพื่อรับช่วงการจัดการ journal ณ ตำแหน่งเดิมก่อน แล้วจึงนำออก ไม่มีการเปลี่ยนแปลงใด ๆ1 ติดตั้ง journal พร้อมใช้งานแล้ว แต่ตัวติดตั้งนี้บันทึกการติดตั้งไม่ได้ เมื่อแก้ปัญหาข้างต้นแล้ว ให้รันคำสั่ง 2 เดิมอีกครั้งเพื่อบันทึกการติดตั้งตัวติดตั้ง Journal ไม่ได้ยืนยันไฟล์ที่มีอยู่ติดตั้ง journal แล้ว แต่ยังติดตั้งโมเดลไม่เสร็จ ไม่มีการนำอะไรออกจาก journal ของคุณ หากต้องการให้เสร็จ ให้รัน: 1 2 แล้วรัน 31 ยังไม่ได้ติดตั้ง journal จึงต้อง 2 คำสั่ง 3 เดิมอีกครั้งตัวติดตั้งแอปสำหรับ mac ไม่นำแอปออกตัวติดตั้งแอปสำหรับ mac ใช้ช่องทางเผยแพร่ปัจจุบันแอปสำหรับ mac อัปเดตเอง เปิดแต่ละแอปเพื่ออัปเดตการเปลี่ยนเส้นทางดาวน์โหลดสำหรับ mac มีรูปแบบไม่ถูกต้องการดาวน์โหลดสำหรับ mac ถูกเปลี่ยนเส้นทางออกนอกช่องทางเผยแพร่ที่อนุมัติฐานข้อมูลแพ็กเกจระบุรายการที่ไม่ใช่ไฟล์สำหรับแพ็กเกจ 1: 21แพ็กเกจ 2 ไม่ตรงกับรุ่นที่ลงลายเซ็นแล้วแพ็กเกจ 1 บนเครื่องนี้ใช้กับ 2 ส่วนรุ่นนี้ใช้กับ 3แพ็กเกจ 1 บนเครื่องนี้ (2) ใหม่กว่ารุ่นนี้ติดตั้งแพ็กเกจ 1 บนเครื่องนี้ยังไม่สมบูรณ์ ให้ตรวจสอบด้วย 2 ก่อนตอนนี้อัปเดตแพ็กเกจ 1 บนเครื่องนี้ได้ด้วยตัวติดตั้งนี้แอป solstone ยังเริ่มทำงานบนเครื่องนี้ไม่ได้ เพราะขาดไลบรารีที่จำเป็น1 ให้ติดตั้งด้วย 2 แล้วรันคำสั่งเดิมอีกครั้งแอป solstone รับช่วงการทำงานจาก solstone สำหรับ tmux ไม่ได้: 1แอป solstone รับช่วงการทำงานจาก solstone สำหรับ tmux ไม่ได้ (รหัสจบการทำงาน 1)เวอร์ชันที่เลือกไม่ตรงกับหลักฐานการติดตั้งเวอร์ชันที่เลือกไม่ตรงกับบันทึกการเผยแพร่เวอร์ชันที่เลือกมีบันทึกค่าแฮชไม่ถูกต้องเวอร์ชันที่เลือกไม่มีบันทึก 1เวอร์ชันที่เลือกไม่ได้อยู่ในไดเรกทอรีจริงจากนั้นเปิด solstone จากเมนูแอป แท็บ journal จะค้นหา journal ของคุณ แล้วกดครั้งเดียวเพื่อเชื่อมต่อจากนั้นรัน 1 2 บนเครื่องนี้เพื่อแสดงลิงก์ ให้เปิดลิงก์นั้นบนอีกเครื่องภายใน 1 นาทีเครื่องนี้มี journal อีกชุดใน 1 ที่ติดตั้งด้วยตัวติดตั้งของ journal เอง ตัวติดตั้งนี้จึงจะไม่เปลี่ยนทั้งสองชุด ไม่มีการเปลี่ยนแปลงใด ๆ ดูวิธีใช้ที่ 21 ตัวติดตั้งนี้นำหลักฐานการติดตั้งของตนกลับไปไว้ที่ 2 ไม่ได้1 ตัวติดตั้งนี้ไม่ได้รับช่วงการจัดการ ไม่มีการเปลี่ยนแปลงใด ๆ1 ตัวติดตั้งนี้ไม่ได้รับช่วงการจัดการ journal ของคุณ และ journal ยังทำงานได้ตามเดิมใน 2 3 คำสั่ง 4 เดิมเพื่อลองอีกครั้งขั้นตอนนี้จะติดตั้งแอป solstone ย้าย solstone สำหรับ tmux เข้าแอป แล้วนำ solstone สำหรับ tmux ออก ข้อมูลที่รอส่งจะไปยัง journal ของคุณผ่านแอป solstone ส่วนที่ส่งไม่ได้จะยังอยู่บนเครื่องนี้ขั้นตอนนี้จะย้าย solstone สำหรับ tmux เข้าแอป solstone แล้วนำ solstone สำหรับ tmux ออก ข้อมูลที่รอส่งจะไปยัง journal ของคุณผ่านแอป solstone ส่วนที่ส่งไม่ได้จะยังอยู่บนเครื่องนี้ หากยังไม่ได้จับคู่แอป solstone แอปจะจับคู่กับ journal ที่ solstone สำหรับ tmux ใช้อยู่รุ่นนี้ยืนยันโปรแกรม journal ที่ติดตั้งไว้ไม่ได้ หากต้องการยืนยันการติดตั้งปัจจุบัน ให้ใช้ตัวติดตั้ง journal จาก 1 โดยระบุพาธนำหน้าการติดตั้ง บทบาท และเวอร์ชัน journal จากหลักฐานการติดตั้งรุ่นนี้ไม่มีรายการไฟล์สำหรับแพ็กเกจ 1ใช้รายการไฟล์ของรุ่นนี้สำหรับแพ็กเกจ 1 ไม่ได้ค่าแฮชของไฟล์ที่ได้จากการบิลด์ tmux ไม่ถูกต้องสมาชิกของไฟล์ที่ได้จากการบิลด์ tmux ขาด 1อาร์เรย์ไฟล์ที่ได้จากการบิลด์ tmux ไม่ถูกต้องแมนิเฟสต์เช็กซัมของ tmuxแมนิเฟสต์เช็กซัมของ tmux ไม่ถูกต้อง (1)แมนิเฟสต์เช็กซัมของ tmux ขาด 1ลายเซ็นของเช็กซัม tmuxค่าแฮชของไฟล์ปฏิบัติการ tmux ไม่ถูกต้องข้อมูลระบุตัวของไฟล์ปฏิบัติการ tmux ไม่ตรงกับรายการแพลตฟอร์มที่เลือกข้อมูลระบุตัวของ tmux แบบเนทีฟไม่ตรงกับรายการแพลตฟอร์มที่เลือกค่าแฮชของไฟล์ที่เลือกสำหรับ tmux ไม่ตรงกับเช็กซัมที่ลงลายเซ็นแล้วชื่อไฟล์ tmux ที่เลือกไม่ตรงกับช่องทางของตัวสร้างช่องทาง tmux ที่เลือกไม่ถูกต้อง  - tmux: ส่วนเชื่อมต่อ solstone กับ tmux (บทบาท: tmux, เวอร์ชัน: 1)
คอมมิตต้นทางของ tmux ไม่ถูกต้องไฟล์บิลด์ tmux สำหรับเป้าหมายนี้ไม่ตรงกับรายการแพลตฟอร์มที่เลือกแมนิเฟสต์เป้าหมายของ tmuxแมนิเฟสต์เป้าหมายของ tmux มีไฟล์ที่ได้จากการบิลด์ที่เลือกซ้ำกันค่าแฮชของแมนิเฟสต์เป้าหมาย tmux ไม่ตรงกับเช็กซัมที่ลงลายเซ็นแล้วแมนิเฟสต์เป้าหมายของ tmux ไม่ถูกต้อง (1)แมนิเฟสต์เป้าหมายของ tmux ขาด 1แมนิเฟสต์เป้าหมายของ tmux ไม่มีไฟล์ที่ได้จากการบิลด์ที่เลือกไม่รองรับ 1 ของเป้าหมาย tmuxหากต้องการเพิ่มแอป solstone บนเครื่องนี้ ให้รัน:ตั้งค่าให้เสร็จโดยเปิดที่อยู่ของ journal ของคุณที่ลงท้ายด้วย 1 ซึ่งมักเป็น 2หากต้องการรับการอัปเดตผ่านตัวอัปเดตของระบบ ให้เพิ่มคลังแพ็กเกจ solstone: 1เขียนไปยังไดเรกทอรีหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรี 1 ไม่ได้หลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 มีพาธไฟล์ปฏิบัติการที่ไม่ปลอดภัยหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 มีเป้าหมายที่ไม่ปลอดภัยหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 ไม่ตรงกับสถานะการติดตั้งหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 มีนโยบายบริการไม่ถูกต้องหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 ไม่สมบูรณ์หลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 ไม่มีนโยบายบริการหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีสำหรับ 1 อ้างถึงพาธนอกส่วนที่ตนเป็นเจ้าของพาธไปยังหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีไม่ชี้ไปยังไฟล์ปกติที่อ่านได้พาธ 1 ไปยังหลักฐานการติดตั้งตามโครงสร้างไดเรกทอรีไม่ชี้ไปยังไฟล์ปกติสถานะโครงสร้างไดเรกทอรีสำหรับ 1 เปลี่ยนก่อนติดตั้งสถานะโครงสร้างไดเรกทอรีสำหรับ 1 ไม่มีหลักฐานความเป็นเจ้าของสถานะโครงสร้างไดเรกทอรีสำหรับ 1 ไม่สมบูรณ์แพ็กเกจ 1 ที่ยังไม่ได้กำหนดค่าไม่ตรงกับการติดตั้งที่รอดำเนินการแพ็กเกจ 1 ที่ยังไม่ได้กำหนดค่าไม่มีการติดตั้งที่รอดำเนินการตรงกัน ให้ตรวจดู 2ถอนการติดตั้งเสร็จแล้วตัวจัดการถอนการติดตั้งทำงานไม่สำเร็จสำหรับ 1ไม่พบตัวจัดการถอนการติดตั้งสำหรับ 1ไม่รู้จักอาร์กิวเมนต์: 1ไม่รู้จักช่องทาง: 1ไม่รู้จักส่วนประกอบ: 1ไม่รู้จักส่วนประกอบสำหรับ mac: 1desktop ไม่รองรับสถาปัตยกรรม: 1tmux ไม่รองรับสถาปัตยกรรม: 1ไม่รองรับ 1: 2ไม่รองรับสคีม URL: 1อัปเกรดเสร็จแล้วURL มีส่วนอ้างอิงย่อยที่ไม่อนุญาต: 1URL มีส่วน userinfo ที่ไม่อนุญาต: 1หากต้องการใช้แอปในเชลล์นี้: 1แมนิเฟสต์ไม่มีตัวแปรรูปแบบ 1 สำหรับ 2 บน 3ยืนยันการติดตั้ง Journal ก่อนนำออกเลยไม่พบไม่ได้ย้าย 1 เข้าที่โดยไม่มีหลักฐานของตัวติดตั้งนี้ ตัวติดตั้งนี้จึงจะไม่เปลี่ยนการติดตั้งนั้น ไม่มีการเปลี่ยนแปลงใด ๆjournal ของคุณและแอป solstone อัปเดตเอง โดยตรวจสอบเวอร์ชันใหม่วันละครั้งและติดตั้งเบื้องหลัง journal ของคุณจะไม่เริ่มใหม่เอง เวอร์ชันใหม่จะเริ่มทำงานเมื่อ journal เริ่มทำงานครั้งถัดไป หากต้องการปิด: 1ตอนนี้อัปเดต journal ของคุณด้วยตัวติดตั้งนี้ได้ที่ตำแหน่งเดิม: 1journal ของคุณอัปเดตเอง โดยตรวจสอบเวอร์ชันใหม่วันละครั้งและติดตั้งเบื้องหลัง เวอร์ชันใหม่จะเริ่มทำงานเมื่อ journal เริ่มทำงานครั้งถัดไป หากต้องการปิด: 11 อัปเดต journal ของคุณที่ตำแหน่งเดิมใน 2 แล้ว แต่ตัวติดตั้งนี้ไม่ได้รับช่วงการจัดการ เมื่อแก้ปัญหาข้างต้นแล้ว ให้รันคำสั่ง 3 เดิมอีกครั้งตัวจัดการแพ็กเกจของคุณ
SOLSTONE_PACK_th
}
_sol_load_hi() {
    _sol_pack_load <<'SOLSTONE_PACK_hi'
  1) उपलब्ध सभी घटक (जर्नल, डेस्कटॉप)
  1) उपलब्ध सभी घटक (जर्नल, डेस्कटॉप, tmux)
  1) जर्नल ऐप और solstone ऐप
  2) सिर्फ़ जर्नल ऐप
  2) सिर्फ़ जर्नल
  3) सिर्फ़ डेस्कटॉप
  3) सिर्फ़ solstone ऐप
  3) सिर्फ़ solstone ऐप (टर्मिनल शामिल है, डेस्कटॉप हो या न हो)
  4) सिर्फ़ tmux
इंस्टॉलर चलाने के लिए होम डायरेक्टरी चाहिएजर्नल पहले से इंस्टॉल है 1 मदद के लिए 2 देखें1 या 2 पैकेज से जर्नल पहले से इंस्टॉल है 3 इस इंस्टॉलर से हटाने के लिए इसे पहले 4 के साथ चलाएँ। इससे इंस्टॉलेशन दर्ज होगा। फिर उसे हटाएँ।1 या 2 पैकेज से जर्नल पहले से इंस्टॉल है 3 इस इंस्टॉलर से अपडेट करने के लिए इसे 4 के साथ चलाएँ।1 में जर्नल पहले से इंस्टॉल है 21 में जर्नल पहले से इंस्टॉल है 2 उस जर्नल का इंस्टॉलेशन पूरा करने या उसे अपडेट करने के लिए चलाएँ: 3इस कंप्यूटर पर जर्नल का एक पैकेज भी इंस्टॉल हैसेटअप के बाद 12 खोलें और जोड़ी का लिंक बनाने के लिए "डिवाइस की जोड़ी बनाएँ" चुनें।सेटअप के बाद 1 2 चलाएँ और जोड़ी का लिंक बनाने के लिए "डिवाइस की जोड़ी बनाएँ" चुनें।सेटअप के बाद इस कंप्यूटर पर 1 2 चलाएँ। एक मिनट के अंदर दूसरे कंप्यूटर पर लिंक खोलें और जोड़ी का लिंक बनाने के लिए "डिवाइस की जोड़ी बनाएँ" चुनें।चुने गए सभी घटक इंस्टॉल हो गए1 पर पैकेज का खाली इंस्टॉलेशन रिकॉर्ड रह गया
मौजूदा जर्नल इंस्टॉलेशन निचले स्तर का जर्नल सेटअप इस्तेमाल करता है। उसे 1 2 से अपडेट करें।1 2, और 3। कुछ नहीं बदला गया। ठीक करने के लिए 4, फिर इंस्टॉलर दोबारा चलाएँ।1 पर ट्री लॉक किसी दूसरे प्लेटफ़ॉर्म इंस्टॉलेशन के पास हैइंस्टॉलेशन के दौरान 1 मिला। कुछ भी बदला नहीं गया।solstone प्लेटफ़ॉर्म पर 1 आर्किटेक्चर समर्थित नहीं हैMac के लिए उपलब्ध घटक: जर्नल ऐप, solstone ऐपशुरुआती सेटअप के अनुबंध का वर्शन 1 समर्थित नहीं है (>= 2 चाहिए)शुरुआती सेटअप का रिविज़न 1 समर्थित नहीं है (>= 2 चाहिए)1 का इस्तेमाल 2 या 3 के साथ नहीं कर सकते1 में कंट्रोल कैरेक्टर नहीं हो सकतेjournal और cli को एक साथ इंस्टॉल नहीं कर सकते (स्रोत स्पष्ट नहीं है)1 2, 3, 4, 5 या 6 के साथ चुनें कि क्या इंस्टॉल करना है। उदाहरण के लिए: 71 2, 3, 4 या 5 के साथ चुनें कि क्या इंस्टॉल करना है। उदाहरण के लिए: 61 या 2 चुनेंघटक 1 पर ट्री और पैकेज, दोनों इंस्टॉलेशन का दावा हैघटक 1 इंस्टॉल नहीं है। अपग्रेड से कुछ नया इंस्टॉल नहीं होता।घटक 1 पैकेज के प्रबंधन में हैघटक 1 ट्री के प्रबंधन में है1 में असमर्थित शेल या पाथ सिंटैक्स है1 का current पॉइंटर एक ही चरण में प्रकाशित नहीं हो सका1 का सार्वजनिक पॉइंटर एक ही चरण में प्रकाशित नहीं हो सकाट्री इंस्टॉलेशन का रिकॉर्ड एक ही चरण में प्रकाशित नहीं हो सका1 में सुरक्षित स्टेजिंग डायरेक्टरी नहीं बन सकीघटक के लिए लक्ष्य 1 नहीं बनाया जा सकापब्लिक बाइनरी डायरेक्टरी 1 नहीं बन सकीइंस्टॉलर का कार्यक्षेत्र नहीं बन सकाट्री रिकॉर्ड की डायरेक्टरी 1 नहीं बन सकीसत्यापित 1 डिस्क इमेज अलग नहीं हो सकीट्री अनइंस्टॉलेशन का खाली रिकॉर्ड हटाया नहीं जा सका1 डाउनलोड करके सत्यापित नहीं हो सका। अपना कनेक्शन या 2 जाँचें, फिर कोशिश करें।1 से डाउनलोड नहीं हो सका; ऊपर दिखी किसी भी त्रुटि को जाँचें और फिर कोशिश करें1 को उस जगह नहीं निकाला जा सका जिसका पता उसकी सामग्री से तय होता हैसत्यापित 1 आर्काइव से फ़ाइलें नहीं निकाली जा सकीं।1 को 2 में इंस्टॉल नहीं किया जा सकाजर्नल का प्रबंधन लेने से पहले इंस्टॉलेशन रिकॉर्ड की कॉपी नहीं रखी जा सकी। कुछ नहीं बदला गया।1 को चलाने योग्य नहीं बनाया जा सका1 के इंस्टॉल हैंडलर को चलाने योग्य नहीं बनाया जा सका1 के अनइंस्टॉल हैंडलर को चलाने योग्य नहीं बनाया जा सकाडाउनलोड की गई 1 डिस्क इमेज माउंट नहीं हो सकी1 के लिए माउंट पॉइंट तैयार नहीं हो सकाइंस्टॉलर रनटाइम तैयार नहीं हो सकापैकेज रिकॉर्ड का अनुभाग सुरक्षित नहीं रखा जा सका1 के लिए पैकेज रिकॉर्ड का अनुभाग सुरक्षित नहीं रखा जा सका1 के लिए पैकेज रिकॉर्ड का अनुभाग सुरक्षित नहीं रखा जा सका1 रिकॉर्ड का अनुभाग सुरक्षित नहीं रखा जा सका1 रिकॉर्ड का अपरिवर्तित अनुभाग सुरक्षित नहीं रखा जा सकाइंस्टॉलर का कार्यक्षेत्र सुरक्षित नहीं किया जा सकापैकेज रिकॉर्ड प्रकाशित नहीं हो सकापैकेज अनइंस्टॉलेशन का रिकॉर्ड प्रकाशित नहीं हो सकाताज़ा पैकेज रिकॉर्ड प्रकाशित नहीं हो सकापैकेज रिकॉर्ड का हेडर प्रकाशित नहीं हो सकाट्री रिकॉर्ड का हेडर प्रकाशित नहीं हो सकाट्री अनइंस्टॉलेशन का रिकॉर्ड प्रकाशित नहीं हो सकापैकेज 1 की जानकारी नहीं ली जा सकी1 के पैकेज की पहचान पूछी नहीं जा सकी1 पढ़ा नहीं जा सका1 के पैकेज की पहचान पढ़ी नहीं जा सकीपैकेज रिकॉर्ड पढ़ा नहीं जा सका1 पैकेज से इंस्टॉल हुई फ़ाइलें पढ़ी नहीं जा सकीं।पॉइंटर 1 की अनुपस्थिति दर्ज नहीं हो सकीमौजूदा पाथ 1 दर्ज नहीं हो सकामौजूदा पॉइंटर 1 दर्ज नहीं हो सका1 की स्थिति दर्ज नहीं हो सकीलंबित जर्नल इंस्टॉलेशन दर्ज नहीं हो सकापूरा हुआ ट्री रिकॉर्ड हटाया नहीं जा सका1। 2 पर अधूरा पेलोड हटाया नहीं जा सकाजर्नल के प्रबंधन के पॉइंटर हटाए नहीं जा सकेजर्नल पेलोड के वर्शन हटाए नहीं जा सकेपैकेज 1 हटाया नहीं जा सका; ऊपर दिया आउटपुट जाँचें1 का current पॉइंटर हटाया नहीं जा सकाआपकी शेल स्टार्टअप फ़ाइलों से जर्नल की 1 पंक्तियाँ हटाई नहीं जा सकीं1 पेलोड हटाया नहीं जा सका1 का सार्वजनिक पॉइंटर हटाया नहीं जा सकापैकेज रिकॉर्ड की स्थिति रखी नहीं जा सकीपैकेज रिकॉर्ड की स्थिति रखी नहीं जा सकी1 का current पॉइंटर स्टेज नहीं हो सकाहैंडलर को पिछली स्थिति में लौटाने की जानकारी स्टेज नहीं हो सकी1 को 2 में स्टेज नहीं किया जा सकाइंस्टॉलर रनटाइम स्टेज नहीं हो सकापैकेज घटक का रिकॉर्ड स्टेज नहीं हो सकापैकेज रिकॉर्ड स्टेज नहीं हो सकापैकेज रिकॉर्ड का पठन स्टेज नहीं हो सकापॉइंटर रोलबैक की स्थिति स्टेज नहीं हो सकी1 का सार्वजनिक पॉइंटर स्टेज नहीं हो सकाताज़ा पैकेज रिकॉर्ड स्टेज नहीं हो सका1 के लिए सेवा रोलबैक स्टेज नहीं हो सकासेवा रोलबैक की स्थिति स्टेज नहीं हो सकीपैकेज रिकॉर्ड का हेडर स्टेज नहीं हो सकालंबित जर्नल रिकॉर्ड स्टेज नहीं हो सका1 रिकॉर्ड का अनुभाग स्टेज नहीं हो सकाट्री इंस्टॉलेशन का रिकॉर्ड स्टेज नहीं हो सकाट्री रिकॉर्ड का हेडर स्टेज नहीं हो सकाट्री अनइंस्टॉलेशन का रिकॉर्ड स्टेज नहीं हो सकाइंस्टॉल की गई 1 फ़ाइलों का हस्ताक्षरित रिलीज़ से सत्यापन नहीं हो सका। नई रिलीज़ इंस्टॉल करें।इंस्टॉलर रनटाइम लिखा नहीं जा सका1 का क्रिप्टोग्राफ़िक सत्यापन विफल रहाMac ऐप इंस्टॉल करने के लिए 1 चाहिए1 का मौजूदा पाथ है, लेकिन वह प्लेटफ़ॉर्म से प्रबंधित सिमलिंक नहीं है1 का current पॉइंटर उसके रिकॉर्ड से मेल नहीं खाताडेस्कटॉप की तैयार फ़ाइल का डाइजेस्ट अमान्य हैडेस्कटॉप की तैयार फ़ाइल की प्रविष्टि में 1 नहीं हैडेस्कटॉप की तैयार फ़ाइलों का ऐरे अमान्य हैडेस्कटॉप के Cargo.lock का डाइजेस्ट अमान्य हैनेटिव डेस्कटॉप की तैयार फ़ाइल चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीनेटिव डेस्कटॉप की पहचान चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीनेटिव डेस्कटॉप मैनिफ़ेस्टनेटिव डेस्कटॉप मैनिफ़ेस्ट में चुनी गई तैयार फ़ाइलें एक से ज़्यादा बार हैंनेटिव डेस्कटॉप मैनिफ़ेस्ट अमान्य है (1)नेटिव डेस्कटॉप मैनिफ़ेस्ट में 1 नहीं हैनेटिव डेस्कटॉप मैनिफ़ेस्ट में चुनी गई तैयार फ़ाइल नहीं हैनेटिव डेस्कटॉप मैनिफ़ेस्ट का 1 समर्थित नहीं हैनेटिव डेस्कटॉप का हस्ताक्षरडेस्कटॉप के लिए चुनी गई फ़ाइल का नाम उसके निर्माता के रूट से मेल नहीं खाताडेस्कटॉप के लिए चुना गया रूट अमान्य है  - desktop: solstone डेस्कटॉप (भूमिका: desktop, वर्शन: 1)
डेस्कटॉप का स्रोत कमिट अमान्य है1 डिस्क इमेजsolstone सिर्फ़ आगे की ओर अपडेट करता है (1, 2 से पुराना है)। कुछ नहीं बदला गया। अगर आपने 3 दिया था, तो सबसे नई रिलीज़ इंस्टॉल करने के लिए उसके बिना इंस्टॉलर दोबारा चलाएँ।डाउनलोड करें1 डाउनलोड नहीं हो सका; ऊपर दिखी किसी भी त्रुटि को जाँचें और फिर कोशिश करें1 डाउनलोड हो रहा हैDebian पैकेज के वर्शन की तुलना के लिए 1 चाहिएपैकेज का प्रबंधन कौन करता है, यह पता लगाने के लिए 1 चाहिए1 की चलाने योग्य फ़ाइल उसके रिकॉर्ड से मेल नहीं खाती1 की चलाने योग्य फ़ाइल प्रबंधन में नहीं हैनिकाले गए ट्री में चलाने योग्य फ़ाइल 1 नहीं मिली1 पर ऐप बंडल होना चाहिए था1 डाउनलोड नहीं हो सकाजर्नल सेटअप के लिए नकली पैकेज रूट चाहिए2 पैकेज में मौजूद 1 का मिलान हस्ताक्षरित रिलीज़ से नहीं हुआ।सेटअप पूरा करें: 1 2सेटअप पूरा करें: 12अभी खुले ब्राउज़र में सेटअप पूरा करें। उसे बंद कर दें तो यह चलाएँ: 1 2दूसरे कंप्यूटर से 1 के ज़रिए जर्नल के पोर्ट फ़ॉरवर्ड करें:2 पैकेज की 1 फ़ाइल मौजूद नहीं है या सामान्य फ़ाइल नहीं है।पैकेज 1 इंस्टॉल नहीं हो सका; ऊपर दिया आउटपुट जाँचें1 स्कीम की अनुमति सिर्फ़ लूपबैक होस्ट के लिए है: 23 से 1 स्थिति 2 मिली3 डाउनलोड करते समय 1 स्थिति 2 मिली1 होस्ट मंज़ूर नहीं है: 2current पॉइंटर प्रकाशित करने से पहले विफलता डाली गईट्री अनइंस्टॉलेशन में व्यवधान डाला गयाइंस्टॉल पूरा हुआ।इंस्टॉलेशन डायरेक्टरी: 11 का इंस्टॉल हैंडलर विफल रहा1 का इंस्टॉल हैंडलर मौजूद नहीं है1 के इंस्टॉलेशन रिकॉर्ड में गलत भूमिका है1 का इंस्टॉलेशन रिकॉर्ड गलत फ़ॉर्मैट में हैइंस्टॉलेशन रिकॉर्ड में 1 का प्रबंधन एक से ज़्यादा बार दर्ज हैइंस्टॉलेशन रिकॉर्ड पढ़ने योग्य सामान्य फ़ाइल नहीं हैइंस्टॉलेशन बीच में रुका। कोई मौजूदा ऐप बदला नहीं गया।इंस्टॉलेशन बीच में रुका। फिर कोशिश करने से पहले इंस्टॉल की गई फ़ाइलें और रिकॉर्ड सुरक्षित रखें।इंस्टॉलेशन बीच में रुकाफ़ाइलें इंस्टॉल हैं, लेकिन उनके प्रबंधन का रिकॉर्ड नहीं हैइंस्टॉल किए गए जर्नल पैकेज का प्रबंधन 1 भूमिका के पास हैइंस्टॉल किए गए पैकेज 1 का एकमात्र पैकेज रिकॉर्ड नहीं हैइंस्टॉल किया गया पैकेज 1 अपेक्षित रिकॉर्ड से मेल नहीं खाताइंस्टॉल किया गया पैकेज 1 पेलोड के रिकॉर्ड से मेल नहीं खाताइंस्टॉल किए गए पैकेज 1 के रिकॉर्ड में अमान्य चरण हैइंस्टॉल किए गए पैकेज 1 के प्रबंधन का रिकॉर्ड नहीं हैइंस्टॉल किए गए पैकेज 1 का आर्किटेक्चर 2 अपेक्षित नहीं थाइंस्टॉल किए गए पैकेज की पहचान प्रस्तावित पैकेज 1 से मेल नहीं खातीइंस्टॉल किए गए पैकेज 1 का वर्शन 2 प्रस्तावित वर्शन 3 से नया है1 के इंस्टॉलेशन की स्थिति का कोई प्लेटफ़ॉर्म रिकॉर्ड नहीं है। इंस्टॉल की गई फ़ाइलें सुरक्षित रखें। प्लेटफ़ॉर्म का प्रबंधन स्थापित नहीं किया जा सकता।इस अपडेट के लिए इंस्टॉल किए गए 1 अपडेट सत्यापन टूल की पुष्टि नहीं हो सकीघटक का अमान्य चुनाव '1'घटक का अमान्य चुनाव '1' (मेनू छोड़ने के लिए चलाएँ: 2। विकल्प: 3)इंस्टॉलर का ऑरिजिन अमान्य है: 1लूपबैक ऑरिजिन अमान्य है: 1प्लेटफ़ॉर्म वर्शन अमान्य है: 1रिलीज़ चैनल अमान्य है: 11 पहले से इंस्टॉल है। अपडेट ऐप के अंदर ही होते हैं।1 ऐप्लिकेशन के लिए उपलब्ध डायरेक्टरी नहीं है'1' दिए गए विकल्पों में नहीं है।
1 में लिखने की अनुमति नहीं है। ऐप डाउनलोड करें और 2 से उसे वहाँ ले जाएँ।इसकी ज़रूरत है ताकि दो इंस्टॉलेशन एक साथ न चलेंहर डाउनलोड की जाँच के लिए इसकी ज़रूरत हैहर डाउनलोड की फ़ाइलें निकालने के लिए इसकी ज़रूरत हैयह 1 से इंस्टॉल नहीं हुआ थाइसका current पॉइंटर पढ़ा नहीं जा सकताइसका current पॉइंटर अपने ट्री से बाहर जाता हैइसके इंस्टॉलेशन रिकॉर्ड में हस्ताक्षर का सत्यापन दर्ज नहीं हैइसके इंस्टॉलेशन रिकॉर्ड का स्कीमा समर्थित नहीं हैइसके इंस्टॉलेशन रिकॉर्ड में एकमात्र 1 नहीं हैइसका इंस्टॉलेशन रिकॉर्ड पढ़ने योग्य फ़ाइल नहीं हैइसका इंस्टॉलेशन रिकॉर्ड ट्री इंस्टॉलेशन का नहीं हैइसका इंस्टॉलेशन रिकॉर्ड बहुत बड़ा हैइसके इंस्टॉलेशन रिकॉर्ड में अमान्य वर्शन दर्ज हैइसके इंस्टॉलेशन रिकॉर्ड में असमर्थित भूमिका या सेटअप स्थिति दर्ज हैइसके इंस्टॉलेशन रिकॉर्ड में रिलीज़ चैनल दर्ज नहीं हैइसका जर्नल कमांड इंस्टॉलेशन रिकॉर्ड वाला वर्शन नहीं बताताइसका जर्नल कमांड मौजूद नहीं हैइसकी वर्शन डायरेक्टरी या current पॉइंटर मौजूद नहीं हैजर्नल की चेकसम साइडकारजर्नल की चेकसम साइडकार चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीजर्नल की चेकसम साइडकार अमान्य है (1)जर्नल की चेकसम साइडकार में ज़रूरी फ़ाइल 1 नहीं हैजर्नल पूरी तरह अनइंस्टॉल नहीं हो सकाजर्नल कमांड अपने प्रबंधित ट्री से मेल नहीं खाताजर्नल का current पॉइंटर प्रबंधन में नहीं हैजर्नल का current पॉइंटर पढ़ा नहीं जा सकताजर्नल का current पॉइंटर अपने प्रबंधित ट्री से बाहर जाता हैजर्नल का मौजूदा लक्ष्य मौजूद नहीं हैजर्नल का इंस्टॉलेशन रिकॉर्ड इंस्टॉलेशन की स्थिति से मेल नहीं खाताजर्नल इंस्टॉलेशन पूरा नहीं हुआ। ऊपर उसका आउटपुट देखें।जर्नल लॉन्चर इंस्टॉलेशन की स्थिति से मेल नहीं खाताजर्नल लॉन्चर का वर्शन उसके रिकॉर्ड से मेल नहीं खाताजर्नल के शुरुआती सेटअप का न्यूनतम रिविज़न अमान्य हैनेटिव जर्नल का फ़ाइल मैप चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातानेटिव जर्नल की पहचान चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीनेटिव जर्नल का मैनिफ़ेस्टनेटिव जर्नल का मैनिफ़ेस्ट अमान्य है (1)नेटिव जर्नल के मैनिफ़ेस्ट में 1 नहीं हैनेटिव जर्नल के मैनिफ़ेस्ट में ज़रूरी फ़ाइल 1 नहीं हैनेटिव जर्नल का हस्ताक्षरजर्नल के पेलोड में असमर्थित सिमलिंक हैजर्नल रिलीज़ का कमिट अमान्य हैजर्नल रिलीज़ का फ़ील्ड 1 चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खाताजर्नल रिलीज़ की पहचान चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीजर्नल रिलीज़ लॉक का डाइजेस्ट अमान्य हैजर्नल रिलीज़ का मेटाडेटाजर्नल रिलीज़ का मेटाडेटा अमान्य है (1)जर्नल के लिए चुनी गई फ़ाइल का नाम उसके निर्माता के रूट से मेल नहीं खाताजर्नल के लिए चुना गया रूट अमान्य हैजर्नल सेटअप पूरा नहीं हुआ। ऊपर उसका आउटपुट देखें। समस्या ठीक हो जाने पर वही 1 कमांड दोबारा चलाएँ। अगर मॉडल इंस्टॉलेशन पूरा नहीं हुआ, तो पहले 2 3 चलाएँ।  - journal: solstone जर्नल (भूमिका: journal/cli, वर्शन: 1)
आपका जर्नल आपके ब्राउज़र में खुलेगा। उसकी अपनी विंडो के लिए डेस्कटॉप लाइब्रेरी इंस्टॉल करने के लिए 1 चलाएँ।आपका जर्नल आपके ब्राउज़र में खुलेगा। इस कंप्यूटर पर जर्नल विंडो इस्तेमाल करने के लिए solstone डेस्कटॉप का सिस्टम पैकेज उसके AppArmor प्रोफ़ाइल के साथ इंस्टॉल करें।सबसे नया प्लेटफ़ॉर्म वर्शन अमान्य हैसबसे नए वर्शन का जवाब गलत फ़ॉर्मैट में हैmacOS ने डाउनलोड किया गया 1 स्वीकार नहीं कियाmacOS ने डाउनलोड की गई 1 डिस्क इमेज स्वीकार नहीं कीmacOS ने इंस्टॉल किया गया 1 स्वीकार नहीं कियाmacOS का वर्शन पता नहीं चलाmacOS वर्शन 1 समर्थित नहीं हैमैनिफ़ेस्ट के कैटलॉग का निर्देशांक माँगे गए निर्देशांक से मेल नहीं खातामैनिफ़ेस्ट के 1 में अनुमत सीमा से ज़्यादा अंक हैंमैनिफ़ेस्ट का 1 अमान्य हैमैनिफ़ेस्ट में कुंजियाँ दोहराई गई हैं (1)मैनिफ़ेस्ट में ज़रूरी फ़ील्ड 1 नहीं हैमैनिफ़ेस्ट का चैनल माँगे गए चैनल से मेल नहीं खातामैनिफ़ेस्ट का चैनल अमान्य हैमैनिफ़ेस्ट में इंस्टॉलर का न्यूनतम रिविज़न अमान्य हैमैनिफ़ेस्ट की प्लेटफ़ॉर्म कुंजी की ID अंदर दर्ज पिन से मेल नहीं खातीमैनिफ़ेस्ट की प्लेटफ़ॉर्म कुंजी की ID अमान्य हैमैनिफ़ेस्ट का प्लेटफ़ॉर्म वर्शन माँगे गए निर्देशांक से मेल नहीं खातामैनिफ़ेस्ट का प्लेटफ़ॉर्म वर्शन अमान्य हैमैनिफ़ेस्ट का प्रोटोकॉल वर्शन 1 होना चाहिएRFC 8785 स्कीमा की अनुमत सूची वाले पार्सर ने मैनिफ़ेस्ट अस्वीकार कर दिया (1)मैनिफ़ेस्ट के लिए कम से कम इंस्टॉलर रिविज़न 1 चाहिए (मौजूदा इंस्टॉलर का रिविज़न 2 है)सत्यापन के दौरान 1 उपलब्ध नहीं रहा। इंस्टॉलर दोबारा चलाएँ।क्या tmux के लिए solstone को solstone ऐप में ले जाएँ? 1 या 2 लिखें: 2 से एक से अधिक रीडायरेक्ट मिले या 200 के अलावा कोड मिला (1)desktop घटक के लिए नेटिव प्राधिकरण 1 '2' अपेक्षित पिन '3:4' से मेल नहीं खाता4 घटक के लिए नेटिव प्राधिकरण 1 '2' अपेक्षित पिन '3' से मेल नहीं खाता1 के लिए मान चाहिए1 के लिए मान चाहिए। 2 देखें।1 के लिए डायरेक्टरी का पूरा पाथ चाहिए1 2 के लिए 3 चाहिए, जो नहीं मिला। कुछ नहीं बदला गया। ठीक करने के लिए 4 छोड़ दें। इंस्टॉलर अपना डिफ़ॉल्ट ट्री रूट इस्तेमाल करेगा।न तोअब ऐप मेनू से solstone खोलें। उसका "जर्नल" टैब इस कंप्यूटर पर जर्नल ढूँढ़ता है या दूसरे कंप्यूटर के जर्नल का जोड़ी बनाने वाला लिंक लेता है।कोई घटक नहीं चुना गयाकोई घटक नहीं चुना गया (मेनू छोड़ने के लिए चलाएँ: 1। विकल्प: 2)अपग्रेड के लिए कोई इंस्टॉल किया गया घटक नहीं मिला1 2 और न ही 31। आपके जर्नल से कुछ भी नहीं हटाया गया। 2 वही 3 कमांड दोबारा चलाएँ। इससे जर्नल का इंस्टॉलेशन पूरा हो जाएगा।सूचना: 1सूचना: 1 इंस्टॉल हो गया, लेकिन उसकी डिस्क इमेज अब भी माउंट है।इस कंप्यूटर पर solstone ऐप आपकी स्क्रीन, ऑडियो या डेस्कटॉप गतिविधि से तब तक सामग्री नहीं लेगा, जब तक आप ऐप में इन्हें चालू नहीं करते।ऊपर की समस्या ठीक हो जाने पर चलाएँऊपर की समस्या ठीक हो जाने पर चलाएँsolstone डाउनलोड करने के लिए इनमें से एक चाहिएsolstone पर ऑपरेटिंग सिस्टम 1 समर्थित नहीं हैया अपने ऐप मेनू से solstone खोलें। उसका "जर्नल" टैब आपका जर्नल ढूँढ़ता है और एक बार दबाने पर कनेक्शन बन जाता है।ऑरिजिन मंज़ूर नहीं है: 1पैकेज कमांड चलाने से पहले उसकी मंज़ूरी चाहिएपैकेज कमांड की योजना इस्तेमाल नहीं की जा सकीपैकेज कमांड को मंज़ूरी नहीं मिलीपैकेज डेटाबेस 1 के पेलोड के रिकॉर्ड की पुष्टि नहीं करतापैकेज डेटाबेस में 1 की पहचान उसके रिकॉर्ड से मेल नहीं खातीपैकेज का सहायक प्रोग्राम 1 पैकेज की योजना नहीं बना सकापैकेज के सहायक प्रोग्राम का PING विफल रहा1 पर पैकेज के सहायक प्रोग्राम की स्क्रिप्ट नहीं मिली1 के पैकेज की पहचान गलत फ़ॉर्मैट में हैपैकेज पर काम करने के लिए 1 की पहुँच चाहिए। 2 चलाकर फिर कोशिश करें या ट्री रूट इस्तेमाल करें।पैकेज पर काम करने के लिए 1 चाहिए। इसे इंस्टॉल करें या ट्री रूट इस्तेमाल करें।पैकेज से प्रबंधित जर्नल लॉन्चर उपलब्ध नहीं हैपैकेज से प्रबंधित लॉन्चर 1 उपलब्ध नहीं हैपैकेज की जाँच में असमर्थित स्थिति मिलीपैकेज की जाँच में उसकी अनुपस्थिति का जवाब गलत फ़ॉर्मैट में मिलापैकेज की जाँच में उसकी पहचान गलत फ़ॉर्मैट में मिलीपैकेज की जाँच का आउटपुट गलत फ़ॉर्मैट में मिला1 के पैकेज का रिकॉर्ड इस होस्ट के रूट से मेल नहीं खाता1 के पैकेज का रिकॉर्ड गलत फ़ॉर्मैट में हैपैकेज डेटाबेस 1 के पैकेज रिकॉर्ड की पुष्टि नहीं करतापैकेज रिकॉर्ड पढ़ने योग्य सामान्य फ़ाइल नहीं हैपैकेज 1 अब भी इंस्टॉल हैपैकेज रूट के लिए 1 चाहिए। इसे इंस्टॉल करें या ट्री रूट इस्तेमाल करें।1 के पैकेज की स्थिति में उसके प्रबंधन का रिकॉर्ड नहीं है1 के पैकेज की स्थिति 2 से जाँचनी होगी1 के पेलोड की डायरेक्टरी प्रबंधन में नहीं हैप्लेटफ़ॉर्म कैटलॉगप्लेटफ़ॉर्म का हस्ताक्षरप्रीव्यू पूरा हुआ। कोई बदलाव नहीं हुआ।प्रीव्यू पूरा हुआ। कोई बदलाव नहीं हुआप्रोडक्शन इंस्टॉलर का ऑरिजिन 1 होना चाहिएसार्वजनिक पाथ 1 है, लेकिन वह प्लेटफ़ॉर्म से प्रबंधित सिमलिंक नहीं है1 का सार्वजनिक पॉइंटर उसके रिकॉर्ड से मेल नहीं खाता1। रिकवरी अधूरी है। जाँच के लिए पेलोड और रिकॉर्ड सुरक्षित रखें।1 से मिले रीडायरेक्ट जवाब में Location हेडर नहीं हैरीडायरेक्ट की स्कीम या अथॉरिटी बदलने की अनुमति नहीं है1 और 2 की जगह इस कंप्यूटर का 3 लॉगिन और पता डालें। उस टर्मिनल को खुला रखें। दूसरे पोर्ट से इस कंप्यूटर का एजेंट आपके दूसरे कंप्यूटर के ब्राउज़र से कनेक्शन पूरा कर सकता है।1 और 2 की जगह इस कंप्यूटर का 3 लॉगिन और पता डालें। उस टर्मिनल को खुला रखें, फिर दूसरे कंप्यूटर पर 45 खोलें। दूसरे पोर्ट से इस कंप्यूटर का एजेंट उस ब्राउज़र से कनेक्शन पूरा कर सकता है।1 का जवाब 2 बाइट से बड़ा हैपैकेज का प्रबंधन कौन करता है, यह पता लगाने के लिए 1 चाहिएचलाएँचलाएँजो व्यक्ति solstone इस्तेमाल करेगा, उसी के खाते से इंस्टॉलर चलाएँ या 1 देकर सेवाएँ उसी के खाते से सेट अप करेंवही 1 कमांड दोबारा चलाएँ।क्या यह पैकेज कमांड चलाएँ? 1 या 2 लिखेंस्कीमा 1 के मैनिफ़ेस्ट में 1 नहीं होना चाहिएस्कीमा 2 के मैनिफ़ेस्ट में 1 नहीं हैस्कीमा 2 के मैनिफ़ेस्ट का वर्शन components.journal.version के बराबर होना चाहिए1-3 में से चुनें या 1 दबाएँ, अगर सिर्फ़ जर्नल ऐप चाहिए: नंबर से घटक चुनें (1-3) या 1 दबाएँ, अगर सिर्फ़ जर्नल चाहिए: नंबर से घटक चुनें (1-4) या 1 दबाएँ, अगर सिर्फ़ जर्नल चाहिए: 1 सेवा हटाने के लिए चुनी गई बाइनरी उपलब्ध नहीं हैचुने गए घटक अनइंस्टॉल हो गएचुने गए Mac ऐप इंस्टॉल हो गए। सेटअप पूरा करने और अपडेट पाने के लिए उन्हें खोलें।1 सेवा पर कार्रवाई विफल रही। ऊपर निदान की जानकारी देखें।1 सेवा हटाई नहीं जा सकीसेवा का सेटअप या उसे शुरू करने का चरण छोड़ दिया गया (1)।2 के लिए 1 मेल नहीं खाता (3 चाहिए था, 4 मिला)
Linux के लिए solstone:

Mac के लिए solstone:
solstone for tmux को solstone ऐप में नहीं ले जाया जा सका; उसे अपनी जगह पर ही छोड़ दिया गयाsolstone for tmux को अभी नहीं ले जाया गया है; अपग्रेड को बाद में फिर चलाएँsolstone for tmux को वहीं रखा गया; उसे ले जाने की मंज़ूरी नहीं दी गईsolstone for tmux को solstone ऐप में ले जाया गया, लेकिन पुराना इंस्टॉल हटाया नहीं जा सकाtmux के लिए solstone को ले जाया नहीं गया। इसके लिए ज़रूरी एक सेटिंग सहेजी नहीं जा सकी।tmux के लिए solstone को solstone ऐप में नहीं ले जाया गया। उसे वहाँ ले जाने के लिए इंस्टॉलर अपने खाते से चलाएँ, root खाते से नहीं।tmux के लिए solstone को solstone ऐप में नहीं ले जाया गया। इस कंप्यूटर पर उसे ले जाने की सुविधा अभी उपलब्ध नहीं है।tmux के लिए solstone को solstone ऐप में नहीं ले जाया गया। 12 नहीं बन सका।macOS पर solstone के लिए Apple Silicon चाहिएsolstone प्लेटफ़ॉर्म कैटलॉग:
solstone के लिए macOS 15 या नया वर्शन चाहिए1 प्रमाणीकरण विफल रहाटर्मिनल solstone ऐप का हिस्सा है। desktop चुनें।टेस्ट के लिए सभी पैकेजों को रीफ़्रेश करने में जानबूझकर विफलता डाली गईवह विकल्प सिर्फ़ Linux इंस्टॉलेशन पर लागू होता हैब्राउज़र नहीं खुल सका। ऊपर का सेटअप लिंक खोलें।ब्राउज़र नहीं खुल सका। ऊपर का कमांड चलाएँ।डेस्कटॉप ऐप 1 के लिए उपलब्ध नहीं हैडाउनलोड किए गए 1 का कोड हस्ताक्षर अमान्य हैडाउनलोड किए गए 1 का बंडल पहचानकर्ता गलत हैडाउनलोड किए गए 1 की साइनिंग टीम गलत हैडाउनलोड किए गए 1 की हस्ताक्षर पहचान पढ़ी नहीं जा सकीडाउनलोड की गई 1 डिस्क इमेज का हस्ताक्षर अमान्य है1 पैकेज से इंस्टॉल हुई फ़ाइलें हस्ताक्षरित रिलीज़ की फ़ाइलें नहीं हैं।इंस्टॉल किए गए 1 का कोड हस्ताक्षर अमान्य हैइंस्टॉल किए गए 1 का बंडल पहचानकर्ता गलत हैइंस्टॉल किए गए 1 की साइनिंग टीम गलत हैइंस्टॉल किए गए 1 की हस्ताक्षर पहचान पढ़ी नहीं जा सकी1 में जर्नल की पहचान नहीं हो सकी, इसलिए इस इंस्टॉलर ने उसका प्रबंधन नहीं लिया: 2। कुछ नहीं बदला गया। मदद के लिए 3 देखें।1 का जर्नल 2 चैनल का इस्तेमाल करता है। उसी चैनल पर रखने के लिए वही कमांड 3 4 के साथ दोबारा चलाएँ। कुछ नहीं बदला गया।1 का जर्नल 2 के तौर पर इंस्टॉल है। उसे अपडेट करने के लिए वही कमांड 3 4 के साथ दोबारा चलाएँ। कुछ नहीं बदला गया।1 का जर्नल जर्नल के अपने इंस्टॉलर से इंस्टॉल हुआ था। इस इंस्टॉलर से उसे हटाने के लिए पहले इसे 2 के साथ चलाएँ। यह जर्नल का वहीं प्रबंधन लेगा। फिर उसे हटाएँ। कुछ नहीं बदला गया।1। जर्नल इंस्टॉल हो गया है और इस्तेमाल के लिए तैयार है, लेकिन यह इंस्टॉलर उसे दर्ज नहीं कर सका। ऊपर की समस्या ठीक हो जाने पर उसे दर्ज करने के लिए वही 2 कमांड दोबारा चलाएँ।जर्नल इंस्टॉलर ने मौजूदा फ़ाइलों का सत्यापन नहीं किया।जर्नल इंस्टॉल है, लेकिन उसके मॉडल का इंस्टॉलेशन पूरा नहीं हुआ। आपके जर्नल से कुछ भी नहीं हटाया गया। पूरा करने के लिए 1 2 चलाएँ, फिर 3।1। जर्नल इंस्टॉल नहीं हुआ, इसलिए 2 वही 3 कमांड दोबारा चलाएँ।Mac ऐप इंस्टॉलर ऐप हटाता नहीं हैMac ऐप इंस्टॉलर मौजूदा रिलीज़ चैनल का इस्तेमाल करता हैMac ऐप अपने आप अपडेट होते हैं। हर ऐप को अपडेट करने के लिए उसे खोलें।Mac डाउनलोड का रीडायरेक्ट गलत फ़ॉर्मैट में हैMac डाउनलोड अपने मंज़ूर रिलीज़ चैनल से बाहर रीडायरेक्ट हुआपैकेज डेटाबेस में 1 पैकेज के लिए फ़ाइल के अलावा कुछ और दर्ज है: 2।12 पैकेज हस्ताक्षरित रिलीज़ से मेल नहीं खाता।इस कंप्यूटर का 1 पैकेज 2 के लिए है और यह रिलीज़ 3 के लिए है।इस कंप्यूटर का 1 पैकेज (2) इस रिलीज़ से नया है।इस कंप्यूटर का 1 पैकेज पूरी तरह इंस्टॉल नहीं है। पहले 2 से उसकी जाँच करें।इस कंप्यूटर का 1 पैकेज अब इस इंस्टॉलर से अपडेट होता है।solstone ऐप अभी इस कंप्यूटर पर शुरू नहीं हो सकता, क्योंकि इसकी कुछ ज़रूरी लाइब्रेरी इंस्टॉल नहीं हैं1। उन्हें 2 से इंस्टॉल करें, फिर वही कमांड दोबारा चलाएँ।solstone ऐप tmux के लिए solstone का प्रबंधन नहीं ले सका: 1solstone ऐप tmux के लिए solstone का प्रबंधन नहीं ले सका (एग्ज़िट कोड 1)यह जो वर्शन चुनता है, वह उसके इंस्टॉलेशन रिकॉर्ड से मेल नहीं खातायह जो वर्शन चुनता है, वह उसके रिलीज़ रिकॉर्ड से मेल नहीं खातायह जो वर्शन चुनता है, उसका डाइजेस्ट रिकॉर्ड अमान्य हैयह जो वर्शन चुनता है, उसका 1 रिकॉर्ड नहीं हैयह जो वर्शन चुनता है, वह वास्तविक डायरेक्टरी नहीं हैफिर अपने ऐप मेनू से solstone खोलें। उसका "जर्नल" टैब आपका जर्नल ढूँढ़ता है और एक बार दबाने पर कनेक्शन बन जाता है।फिर लिंक दिखाने के लिए इस कंप्यूटर पर 1 2 चलाएँ। उस लिंक को एक मिनट के अंदर दूसरे कंप्यूटर पर खोलें।इस कंप्यूटर पर 1 में जर्नल का दूसरा इंस्टॉलेशन है, जो जर्नल के अपने इंस्टॉलर से हुआ था। इसलिए यह इंस्टॉलर दोनों में से किसी को नहीं बदलेगा। कुछ नहीं बदला गया। मदद के लिए 2 देखें।1। यह इंस्टॉलर अपना इंस्टॉलेशन रिकॉर्ड 2 पर वापस नहीं रख सका।1 इस इंस्टॉलर ने उसका प्रबंधन नहीं लिया। कुछ नहीं बदला गया।1। इस इंस्टॉलर ने आपके जर्नल का प्रबंधन नहीं लिया। वह पहले की तरह 2 में काम करता है। 3 फिर कोशिश करने के लिए वही 4 कमांड चलाएँ।इससे solstone ऐप इंस्टॉल होगा, tmux के लिए solstone उसमें चला जाएगा और tmux के लिए solstone हट जाएगा। उसकी बाकी सामग्री solstone ऐप से आपके जर्नल में जाएगी। जो सामग्री वहाँ नहीं जा पाएगी, वह इसी कंप्यूटर पर रहेगी।इससे tmux के लिए solstone, solstone ऐप में चला जाएगा और tmux के लिए solstone हट जाएगा। उसकी बाकी सामग्री solstone ऐप से आपके जर्नल में जाएगी। जो सामग्री वहाँ नहीं जा पाएगी, वह इसी कंप्यूटर पर रहेगी। अगर solstone ऐप की जोड़ी अभी नहीं बनी है, तो वह उसी जर्नल से जोड़ी बनाएगा जिसका इस्तेमाल tmux के लिए solstone करता है।यह रिलीज़ इंस्टॉल किए गए जर्नल प्रोग्राम का सत्यापन नहीं कर सकती। मौजूदा इंस्टॉलेशन को सत्यापित करने के लिए 1 वाला जर्नल इंस्टॉलर चलाएँ और इंस्टॉलेशन रिकॉर्ड में दर्ज प्रीफ़िक्स, भूमिका और जर्नल वर्शन दें।इस रिलीज़ में 1 पैकेज की फ़ाइलों की सूची नहीं है।इस रिलीज़ में 1 पैकेज की फ़ाइलों की सूची इस्तेमाल करने योग्य नहीं है।tmux की तैयार फ़ाइल का डाइजेस्ट अमान्य हैtmux की तैयार फ़ाइल की प्रविष्टि में 1 नहीं हैtmux की तैयार फ़ाइलों का ऐरे अमान्य हैtmux का चेकसम मैनिफ़ेस्टtmux का चेकसम मैनिफ़ेस्ट अमान्य है (1)tmux के चेकसम मैनिफ़ेस्ट में 1 नहीं हैtmux चेकसम का हस्ताक्षरtmux की चलाने योग्य फ़ाइल का डाइजेस्ट अमान्य हैtmux की चलाने योग्य फ़ाइल की पहचान चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीनेटिव tmux की पहचान चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीtmux के लिए चुनी गई तैयार फ़ाइल का डाइजेस्ट हस्ताक्षरित चेकसम से मेल नहीं खाताtmux के लिए चुनी गई फ़ाइल का नाम उसके निर्माता के रूट से मेल नहीं खाताtmux के लिए चुना गया रूट अमान्य है  - tmux: solstone का tmux इंटीग्रेशन (भूमिका: tmux, वर्शन: 1)
tmux का स्रोत कमिट अमान्य हैtmux के लक्ष्य की तैयार फ़ाइल चुनी गई प्लेटफ़ॉर्म प्रविष्टि से मेल नहीं खातीtmux का लक्ष्य मैनिफ़ेस्टtmux के लक्ष्य मैनिफ़ेस्ट में चुनी गई तैयार फ़ाइलें एक से ज़्यादा बार हैंtmux के लक्ष्य मैनिफ़ेस्ट का डाइजेस्ट हस्ताक्षरित चेकसम से मेल नहीं खाताtmux का लक्ष्य मैनिफ़ेस्ट अमान्य है (1)tmux के लक्ष्य मैनिफ़ेस्ट में 1 नहीं हैtmux के लक्ष्य मैनिफ़ेस्ट में चुनी गई तैयार फ़ाइल नहीं हैtmux के लक्ष्य का 1 समर्थित नहीं हैइस कंप्यूटर पर solstone ऐप जोड़ने के लिए चलाएँ:सेटअप पूरा करने के लिए अपने जर्नल का पता अंत में 1 लगाकर खोलें। यह आम तौर पर 2 होता है।अपने सिस्टम के अपडेटर से अपडेट पाने के लिए solstone रिपॉज़िटरी जोड़ें: 1ट्री रिकॉर्ड की डायरेक्टरी 1 में लिखा नहीं जा सकता1 के ट्री रिकॉर्ड में चलाने योग्य फ़ाइल का असुरक्षित पाथ है1 के ट्री रिकॉर्ड में असुरक्षित लक्ष्य है1 का ट्री रिकॉर्ड इंस्टॉलेशन की स्थिति से मेल नहीं खाता1 के ट्री रिकॉर्ड में अमान्य सेवा नीति है1 का ट्री रिकॉर्ड अधूरा है1 के ट्री रिकॉर्ड में सेवा नीति नहीं है1 का ट्री रिकॉर्ड अपने प्रबंधित पाथों से बाहर जाता हैट्री रिकॉर्ड का पाथ पढ़ने योग्य सामान्य फ़ाइल का नहीं हैट्री रिकॉर्ड का पाथ 1 सामान्य फ़ाइल का नहीं हैइंस्टॉलेशन से पहले 1 के ट्री की स्थिति बदल गई1 के ट्री की स्थिति में उसके प्रबंधन का रिकॉर्ड नहीं है1 के ट्री की स्थिति अधूरी हैकॉन्फ़िगर न किया गया पैकेज 1 लंबित इंस्टॉलेशन से मेल नहीं खाताकॉन्फ़िगर न किए गए पैकेज 1 से मेल खाने वाला कोई लंबित इंस्टॉलेशन नहीं है। 2 की जाँच करें।अनइंस्टॉल पूरा हुआ।1 का अनइंस्टॉल हैंडलर विफल रहा1 का अनइंस्टॉल हैंडलर मौजूद नहीं हैअज्ञात आर्ग्युमेंट: 1अज्ञात रूट: 1घटक पहचाना नहीं गया: 1Mac घटक पहचाना नहीं गया: 1डेस्कटॉप के लिए असमर्थित आर्किटेक्चर: 1tmux के लिए असमर्थित आर्किटेक्चर: 1असमर्थित 1: 2असमर्थित URL स्कीम: 1अपग्रेड पूरा हुआ।URL में ऐसा फ़्रैगमेंट है जिसकी अनुमति नहीं है: 1URL में userinfo है, जिसकी अनुमति नहीं है: 1इस शेल में ऐप इस्तेमाल करने के लिए: 1मैनिफ़ेस्ट में 3 पर 2 के लिए 1 वैरिएंट नहीं हैजर्नल हटाने से पहले उसके इंस्टॉलेशन का सत्यापन करें।मिलानहीं मिला1 को उसकी जगह पर नहीं ले जाया गयाइसके लिए इस इंस्टॉलर का रिकॉर्ड नहीं है, इसलिए यह इंस्टॉलर इसे नहीं बदलेगा। कुछ नहीं बदला गया।आपका जर्नल और solstone ऐप अपने आप अपडेट होते हैं। वे दिन में एक बार नया वर्शन ढूँढ़ते हैं और उसे बैकग्राउंड में इंस्टॉल करते हैं। आपका जर्नल कभी अपने आप रीस्टार्ट नहीं होता। जब वह अगली बार शुरू होगा, तब नया वर्शन चलेगा। इसे बंद करने के लिए: 1आपका जर्नल अब इसी इंस्टॉलर से वहीं अपडेट होता है जहाँ वह है: 1आपका जर्नल अपने आप अपडेट होता है। वह दिन में एक बार नया वर्शन ढूँढ़ता है और उसे बैकग्राउंड में इंस्टॉल करता है। अगली बार आपका जर्नल शुरू होगा, तब नया वर्शन चलेगा। इसे बंद करने के लिए: 11। आपका जर्नल वहीं अपडेट हुआ जहाँ वह है, 2 में। इस इंस्टॉलर ने उसका प्रबंधन नहीं लिया। ऊपर की समस्या ठीक हो जाने पर वही 3 कमांड दोबारा चलाएँ।आपका पैकेज मैनेजर
SOLSTONE_PACK_hi
}
_sol_load_my() {
    _sol_pack_load <<'SOLSTONE_PACK_my'
  1) ရနိုင်သမျှ (ဂျာနယ်၊ ဒက်စတော့)
  1) ရနိုင်သမျှ (ဂျာနယ်၊ ဒက်စတော့၊ tmux)
  1) ဂျာနယ်အက်ပ်နှင့် solstone အက်ပ်
  2) ဂျာနယ်အက်ပ်သာ
  2) ဂျာနယ်သာ
  3) ဒက်စတော့သာ
  3) solstone အက်ပ်သာ
  3) solstone အက်ပ်သာ (ဒက်စတော့ ပါသည်ဖြစ်စေ မပါသည်ဖြစ်စေ တာမီနယ် ပါဝင်သည်)
  4) tmux သာ
ထည့်သွင်းရေးပရိုဂရမ်ကို လည်ပတ်ရန် ပင်မဖိုင်လမ်းညွှန် လိုအပ်သည်။ဂျာနယ် ထည့်သွင်းထားပြီးဖြစ်သည်။ 1 အကူအညီကို 2 တွင် ကြည့်ပါ။ဂျာနယ်ကို 1 သို့မဟုတ် 2 ပက်ကေ့ချ်မှ ထည့်သွင်းထားပြီးဖြစ်သည်။ 3 ဤထည့်သွင်းရေးပရိုဂရမ်ဖြင့် ဖြုတ်ရန် 4 ဖြင့် ဦးစွာ အသုံးပြုပြီး ထည့်သွင်းထားမှုကို စာရင်းသွင်းပါ။ ပြီးလျှင် ဖြုတ်ပါ။ဂျာနယ်ကို 1 သို့မဟုတ် 2 ပက်ကေ့ချ်မှ ထည့်သွင်းထားပြီးဖြစ်သည်။ 3 ဤထည့်သွင်းရေးပရိုဂရမ်ဖြင့် အပ်ဒိတ်လုပ်ရန် ယင်းအစား 4 ဖြင့် အသုံးပြုပါ။1 တွင် ဂျာနယ် ထည့်သွင်းထားပြီးဖြစ်သည်။ 21 တွင် ဂျာနယ် ထည့်သွင်းထားပြီးဖြစ်သည်။ 2 ထိုဂျာနယ်ကို အပြီးသတ်ရန် သို့မဟုတ် အပ်ဒိတ်လုပ်ရန် 3 ကို သုံးပါ။ဤကွန်ပျူတာတွင် ဂျာနယ်ပက်ကေ့ချ်တစ်ခုလည်း ထည့်သွင်းထားသည်။ကနဦး စီစဉ်သတ်မှတ်ပြီးလျှင် 12 ကို ဖွင့်ပြီး တွဲချိတ်လင့်ခ် ပြုလုပ်ရန် စက် တွဲချိတ် ကို ရွေးပါ။ကနဦး စီစဉ်သတ်မှတ်ပြီးလျှင် 1 2 ကို သုံးပြီး တွဲချိတ်လင့်ခ် ပြုလုပ်ရန် စက် တွဲချိတ် ကို ရွေးပါ။ကနဦး စီစဉ်သတ်မှတ်ပြီးလျှင် ဤကွန်ပျူတာတွင် 1 2 ကို သုံးပါ။ တစ်မိနစ်အတွင်း အခြားကွန်ပျူတာတွင် လင့်ခ်ကို ဖွင့်ပြီး တွဲချိတ်လင့်ခ် ပြုလုပ်ရန် စက် တွဲချိတ် ကို ရွေးပါ။ရွေးထားသည့် အစိတ်အပိုင်းအားလုံးကို ထည့်သွင်းပြီး။1 တွင် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း အလွတ် ကျန်ခဲ့သည်။
ရှိပြီးသား ဂျာနယ် ထည့်သွင်းမှုက အခြေခံ ဂျာနယ် စတင်ပြင်ဆင်မှုကို သုံးသည်။ 1 2 ဖြင့် အပ်ဒိတ်လုပ်ပါ။1 2။ 3 ဘာကိုမျှ မပြောင်းထားပါ။ ပြင်ဆင်ရန်: 4 (ပြီးလျှင် ထည့်သွင်းရေးပရိုဂရမ်ကို ထပ်သုံးပါ။)အခြား ပလက်ဖောင်း ထည့်သွင်းမှုတစ်ခုက 1 တွင် ဖိုင်အဆင့်ဆင့်အတွက် သော့ကို ရယူထားသည်။ထည့်သွင်းနေစဉ် 1 ပေါ်လာသည်။ ဘာကိုမျှ အစားမထိုးထားပါ။1 ဗိသုကာပုံစံကို solstone ပလက်ဖောင်းက မပံ့ပိုးပါ။mac အတွက် ရနိုင်သည့် အစိတ်အပိုင်းများ — ဂျာနယ်အက်ပ်၊ solstone အက်ပ်စတင်ပြင်ဆင်မှု အင်တာဖေ့စ် သဘောတူသတ်မှတ်ချက် ဗားရှင်း 1 ကို မပံ့ပိုးပါ (>= 2 လိုသည်)။စတင်ပြင်ဆင်မှု ပြင်ဆင်ချက်အဆင့် 1 ကို မပံ့ပိုးပါ (>= 2 လိုသည်)။1 ကို 2 သို့မဟုတ် 3 နှင့် တွဲသုံးမရပါ။1 တွင် ထိန်းချုပ်စာလုံးများ မပါရပါ။journal နှင့် cli နှစ်ခုလုံးကို တစ်ပြိုင်နက် ထည့်သွင်းမရပါ (ရင်းမြစ် မရှင်းလင်း)။1 ဖြင့် 2၊ 3၊ 4၊ 5 သို့မဟုတ် 6 ကို ရွေး၍ ထည့်သွင်းပါ။ ဥပမာ: 71 ဖြင့် 2၊ 3၊ 4 သို့မဟုတ် 5 ကို ရွေး၍ ထည့်သွင်းပါ။ ဥပမာ: 61 သို့မဟုတ် 2 ကို ရွေးပါ။အစိတ်အပိုင်း 1 ကို ဖိုင်အဆင့်ဆင့် စနစ်နှင့် ပက်ကေ့ချ် စနစ် နှစ်ခုလုံးက ပိုင်ဆိုင်ကြောင်း ဖော်ပြထားသည်။အစိတ်အပိုင်း 1 ကို ထည့်သွင်းမထားပါ။ အဆင့်မြှင့်ခြင်းက အသစ် ဘာကိုမျှ မထည့်သွင်းပါ။အစိတ်အပိုင်း 1 ကို ပက်ကေ့ချ် စနစ်က ပိုင်ဆိုင်သည်။အစိတ်အပိုင်း 1 ကို ဖိုင်အဆင့်ဆင့် စနစ်က ပိုင်ဆိုင်သည်။1 တွင် မပံ့ပိုးသည့် shell သို့မဟုတ် လမ်းကြောင်း ရေးထုံး ပါသည်။1 အတွက် လက်ရှိနေရာညွှန်းကို တစ်ဆင့်တည်း အပြီး ထုတ်မပေးနိုင်ပါ။1 အတွက် အများသုံးနေရာညွှန်းကို တစ်ဆင့်တည်း အပြီး ထုတ်မပေးနိုင်ပါ။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းကို တစ်ဆင့်တည်း အပြီး ထုတ်မပေးနိုင်ပါ။1 တွင် ကာကွယ်ထားသည့် ယာယီပြင်ဆင်ရေး ဖိုင်လမ်းညွှန်ကို ဖန်တီးမရပါ။အစိတ်အပိုင်းထားမည့် နေရာ 1 ကို ဖန်တီးမရပါ။အများသုံး binary ဖိုင်လမ်းညွှန် 1 ကို ဖန်တီးမရပါ။ထည့်သွင်းရေးပရိုဂရမ် အလုပ်နေရာကို ဖန်တီးမရပါ။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း ဖိုင်လမ်းညွှန် 1 ကို ဖန်တီးမရပါ။စစ်ဆေးအတည်ပြုပြီးသော 1 ဒစ်ခ်ပုံရိပ်ကို ဖြုတ်မရပါ။ဖိုင်အဆင့်ဆင့် ဖြုတ်မှုမှတ်တမ်း အလွတ်ကို ပယ်ဖျက်မရပါ။1 ကို ဒေါင်းလုဒ်လုပ်ပြီး စစ်ဆေးအတည်ပြုမရပါ။ ချိတ်ဆက်မှုကို စစ်ဆေးပါ သို့မဟုတ် 2 (ပြီးလျှင် ထပ်စမ်းပါ။)1 မှ ဒေါင်းလုဒ်လုပ်မရပါ။ အထက်ပါ အမှားကို စစ်ဆေးပြီး ထပ်စမ်းပါ။1 ကို ၎င်း၏ အကြောင်းအရာအလိုက် လိပ်စာသတ်မှတ်ထားသည့် နေရာသို့ ဖြည်ထုတ်မရပါ။စစ်ဆေးအတည်ပြုပြီးသော 1 စုစည်းဖိုင်ကို ဖြည်ထုတ်မရပါ။1 ကို 2 တွင် ထည့်သွင်းမရပါ။ဂျာနယ်ကို လွှဲယူခြင်း မပြုမီ ထည့်သွင်းမှုမှတ်တမ်း မိတ္တူ သိမ်းမရပါ။ ဘာကိုမျှ မပြောင်းထားပါ။1 ကို လည်ပတ်နိုင်အောင် လုပ်မရပါ။1 ထည့်သွင်းမှု ကိုင်တွယ်သည့် အစိတ်အပိုင်းကို လည်ပတ်နိုင်အောင် လုပ်မရပါ။1 ဖြုတ်မှု ကိုင်တွယ်သည့် အစိတ်အပိုင်းကို လည်ပတ်နိုင်အောင် လုပ်မရပါ။ဒေါင်းလုဒ်လုပ်ထားသော 1 ဒစ်ခ်ပုံရိပ်ကို ချိတ်တင်မရပါ။1 အတွက် ချိတ်တင်မည့်နေရာကို ပြင်ဆင်မရပါ။ထည့်သွင်းရေးပရိုဂရမ်၏ လည်ပတ်ပတ်ဝန်းကျင်ကို ပြင်ဆင်မရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ အပိုင်းကို ဆက်သိမ်းထားမရပါ။1 အတွက် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ အပိုင်းကို ဆက်သိမ်းထားမရပါ။1 အတွက် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ အပိုင်းကို ဆက်သိမ်းထားမရပါ။1 ၏ မှတ်တမ်းအပိုင်းကို ဆက်သိမ်းထားမရပါ။မပြောင်းလဲသော 1 မှတ်တမ်းအပိုင်းကို ဆက်သိမ်းထားမရပါ။ထည့်သွင်းရေးပရိုဂရမ် အလုပ်နေရာကို ကာကွယ်မထားနိုင်ပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ထုတ်မပေးနိုင်ပါ။ပက်ကေ့ချ် ဖြုတ်မှုမှတ်တမ်းကို ထုတ်မပေးနိုင်ပါ။အသစ်ပြန်ယူထားသော ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ထုတ်မပေးနိုင်ပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ ခေါင်းစီးကို ထုတ်မပေးနိုင်ပါ။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း၏ ခေါင်းစီးကို ထုတ်မပေးနိုင်ပါ။ဖိုင်အဆင့်ဆင့် ဖြုတ်မှုမှတ်တမ်းကို ထုတ်မပေးနိုင်ပါ။ပက်ကေ့ချ် 1 ကို မေးမြန်းမရပါ။1 အတွက် ပက်ကေ့ချ် အထောက်အထားကို မေးမြန်းမရပါ။1 ကို ဖတ်မရပါ။1 အတွက် ပက်ကေ့ချ် အထောက်အထားကို ဖတ်မရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ဖတ်မရပါ။1 ပက်ကေ့ချ် ထည့်သွင်းခဲ့သော ဖိုင်များကို ဖတ်မရပါ။မရှိသော နေရာညွှန်း 1 ကို မှတ်သားမရပါ။ရှိပြီးသား လမ်းကြောင်း 1 ကို မှတ်သားမရပါ။ရှိပြီးသား နေရာညွှန်း 1 ကို မှတ်သားမရပါ။1 ၏ အခြေအနေကို မှတ်သားမရပါ။စောင့်ဆိုင်းနေသည့် ဂျာနယ် ထည့်သွင်းမှုကို မှတ်သားမရပါ။ပြီးစီးသော ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းကို ဖယ်ရှားမရပါ။1၊ 2 ရှိ မပြည့်စုံသည့် ထည့်သွင်းဖိုင်များကို ဖယ်ရှားမရပါ။ဂျာနယ် ပိုင်ဆိုင်မှု နေရာညွှန်းများကို ဖယ်ရှားမရပါ။ဂျာနယ် ထည့်သွင်းဖိုင် ဗားရှင်းများကို ဖယ်ရှားမရပါ။ပက်ကေ့ချ် 1 ကို ဖယ်ရှားမရပါ။ အထက်ပါ အထွက်ကို စစ်ဆေးပါ။1 ၏ လက်ရှိနေရာညွှန်းကို ဖယ်ရှားမရပါ။shell စဖွင့်ဖိုင်များမှ ဂျာနယ်၏ 1 စာကြောင်းများကို ဖယ်ရှားမရပါ။1 ထည့်သွင်းဖိုင်များကို ဖယ်ရှားမရပါ။1 ၏ အများသုံးနေရာညွှန်းကို ဖယ်ရှားမရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ အခြေအနေကို ဆက်သိမ်းထားမရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ အခြေအနေကို ဆက်သိမ်းထားမရပါ။1 အတွက် လက်ရှိနေရာညွှန်းကို ကြိုပြင်ဆင်မရပါ။ကိုင်တွယ်သည့် အစိတ်အပိုင်းကို ပြန်ပြောင်းရန် အခြေအနေကို ကြိုပြင်ဆင်မရပါ။1 ကို 2 တွင် ကြိုပြင်ဆင်မရပါ။ထည့်သွင်းရေးပရိုဂရမ်၏ လည်ပတ်ပတ်ဝန်းကျင်ကို ကြိုပြင်ဆင်မရပါ။ပက်ကေ့ချ် အစိတ်အပိုင်း၏ ထည့်သွင်းမှုမှတ်တမ်းကို ကြိုပြင်ဆင်မရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ကြိုပြင်ဆင်မရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ဖတ်ရန် ကြိုပြင်ဆင်မရပါ။နေရာညွှန်းကို ပြန်ပြောင်းရန် အခြေအနေကို ကြိုပြင်ဆင်မရပါ။1 အတွက် အများသုံးနေရာညွှန်းကို ကြိုပြင်ဆင်မရပါ။အသစ်ပြန်ယူထားသော ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ကြိုပြင်ဆင်မရပါ။1 အတွက် ဝန်ဆောင်မှုကို ပြန်ပြောင်းရန် ကြိုပြင်ဆင်မရပါ။ဝန်ဆောင်မှုကို ပြန်ပြောင်းရန် အခြေအနေကို ကြိုပြင်ဆင်မရပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ ခေါင်းစီးကို ကြိုပြင်ဆင်မရပါ။စောင့်ဆိုင်းနေသည့် ဂျာနယ် ထည့်သွင်းမှုမှတ်တမ်းကို ကြိုပြင်ဆင်မရပါ။1 ၏ မှတ်တမ်းအပိုင်းကို ကြိုပြင်ဆင်မရပါ။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းကို ကြိုပြင်ဆင်မရပါ။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း၏ ခေါင်းစီးကို ကြိုပြင်ဆင်မရပါ။ဖိုင်အဆင့်ဆင့် ဖြုတ်မှုမှတ်တမ်းကို ကြိုပြင်ဆင်မရပါ။ထည့်သွင်းထားသော 1 ဖိုင်များကို လက်မှတ်ထိုးထားသည့် ဖြန့်ချိမှုနှင့် တိုက်စစ်အတည်ပြုမရပါ။ ဖြန့်ချိမှုအသစ်ကို ထည့်သွင်းပါ။ထည့်သွင်းရေးပရိုဂရမ်၏ လည်ပတ်ပတ်ဝန်းကျင်ကို ရေးမရပါ။1 ကို စာဝှက်စနစ်ဖြင့် စစ်ဆေးအတည်ပြုမှု မအောင်မြင်ပါ။mac အက်ပ်များ ထည့်သွင်းရန် 1 လိုသည်။1 အတွက် လက်ရှိလမ်းကြောင်း ရှိသော်လည်း ပလက်ဖောင်းက စီမံထားသည့် သင်္ကေတလင့်ခ် မဟုတ်ပါ။1 အတွက် လက်ရှိနေရာညွှန်းက ၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။ဒက်စတော့ ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်၏ digest မမှန်ပါ။ဒက်စတော့ ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်၏ အဖွဲ့ဝင်တွင် 1 မပါပါ။ဒက်စတော့ ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်များ၏ array မမှန်ပါ။ဒက်စတော့ Cargo.lock ဖိုင်ထဲရှိ digest မမှန်ပါ။ဒက်စတော့ native ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်က ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဒက်စတော့ native အထောက်အထားက ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဒက်စတော့ native မန်နီဖက်စ်ဖိုင်ဒက်စတော့ native မန်နီဖက်စ်ဖိုင်တွင် ရွေးထားသည့် ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်များ ထပ်နေသည်။ဒက်စတော့ native မန်နီဖက်စ်ဖိုင် မမှန်ပါ (1)။ဒက်စတော့ native မန်နီဖက်စ်ဖိုင်တွင် 1 မပါပါ။ဒက်စတော့ native မန်နီဖက်စ်ဖိုင်တွင် ရွေးထားသော ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင် မပါပါ။ဒက်စတော့ native မန်နီဖက်စ်ဖိုင်၏ 1 ကို မပံ့ပိုးပါ။ဒက်စတော့ native လက်မှတ်ဒက်စတော့အတွက် ရွေးထားသော ဖိုင်အမည်က ထုတ်လုပ်သည့် လမ်းကြောင်းနှင့် မကိုက်ညီပါ။ဒက်စတော့အတွက် ရွေးထားသော လမ်းကြောင်း မမှန်ပါ။  - desktop: solstone ဒက်စတော့ (အခန်းကဏ္ဍ: desktop၊ ဗားရှင်း: 1)
ဒက်စတော့ ရင်းမြစ် commit မမှန်ပါ။1 ဒစ်ခ်ပုံရိပ်solstone သည် ရှေ့သို့သာ အပ်ဒိတ်လုပ်သည် (1 သည် 2 ထက် ဟောင်းနေသည်)။ ဘာကိုမျှ မပြောင်းထားပါ။ 3 ကို ထည့်ပေးထားပါက နောက်ဆုံးထုတ်ဝေမှုကို ထည့်သွင်းရန် ယင်းမပါဘဲ ထည့်သွင်းရေးပရိုဂရမ်ကို ထပ်သုံးပါ။ဒေါင်းလုဒ်လုပ်1 ဒေါင်းလုဒ် မအောင်မြင်ပါ။ အထက်ပါ အမှားကို စစ်ဆေးပြီး ထပ်စမ်းပါ။1 ကို ဒေါင်းလုဒ်လုပ်နေသည်Debian ပက်ကေ့ချ် ဗားရှင်းများကို နှိုင်းယှဉ်ရန် 1 လိုသည်။ပက်ကေ့ချ် ပိုင်ဆိုင်မှုကို သိရှိရန် 1 လိုသည်။1 အတွက် လည်ပတ်နိုင်သည့်ဖိုင်က ၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။1 အတွက် လည်ပတ်နိုင်သည့်ဖိုင်ကို ပိုင်ဆိုင်ထားခြင်း မရှိပါ။ဖြည်ထားသည့် ဖိုင်အဆင့်ဆင့်အတွင်း လည်ပတ်နိုင်သည့်ဖိုင် 1 ကို ရှာမတွေ့ပါ။1 တွင် အက်ပ်စုစည်းမှုတစ်ခု ရှိရမည်။1 ဒေါင်းလုဒ်လုပ်မှု မအောင်မြင်ပါ။ဂျာနယ် ကနဦး စီစဉ်သတ်မှတ်ရန် ပက်ကေ့ချ် root အတု လိုသည်။2 ပက်ကေ့ချ်မှ 1 သည် လက်မှတ်ထိုးထားသည့် ထုတ်ဝေမှုနှင့် မကိုက်ညီပါ။ကနဦး စီစဉ်သတ်မှတ်မှု အပြီးသတ်ရန် — 1 2ကနဦး စီစဉ်သတ်မှတ်မှု အပြီးသတ်ရန် — 12ခုနက ဖွင့်လာသော ဘရောက်ဇာတွင် ကနဦး စီစဉ်သတ်မှတ်မှုကို အပြီးသတ်ပါ။ ပိတ်လိုက်လျှင် 1 2 ကို သုံးပါ။အခြားကွန်ပျူတာမှ ဂျာနယ်၏ ပေါ့တ်များကို 1 မှတစ်ဆင့် လွှဲပို့ပါ —2 ပက်ကေ့ချ်မှ 1 မရှိပါ သို့မဟုတ် သာမန်ဖိုင် မဟုတ်ပါ။ပက်ကေ့ချ် 1 ကို ထည့်သွင်းမရပါ။ အထက်ပါ အထွက်ကို စစ်ဆေးပါ။1 လိပ်စာစနစ်ကို loopback လက်ခံစက်များအတွက်သာ ခွင့်ပြုသည် — 23 မှ 1 အခြေအနေ 23 ဒေါင်းလုဒ်လုပ်နေစဉ် 1 အခြေအနေ 21 လက်ခံစက်ကို ခွင့်မပြုထားပါ — 2လက်ရှိနေရာညွှန်း မထုတ်ပေးမီ ထည့်သွင်းဖန်တီးထားသည့် ချို့ယွင်းမှုဖိုင်အဆင့်ဆင့် ဖြုတ်နေစဉ် ထည့်သွင်းဖန်တီးထားသည့် ကြားဖြတ်မှုထည့်သွင်းမှု ပြီးဆုံးပါပြီ။ထည့်သွင်းရာ ဖိုင်လမ်းညွှန် — 11 အတွက် ထည့်သွင်းမှု ကိုင်တွယ်သည့် အစိတ်အပိုင်း အလုပ်မလုပ်ပါ။1 အတွက် ထည့်သွင်းမှု ကိုင်တွယ်သည့် အစိတ်အပိုင်း မရှိပါ။1 အတွက် ထည့်သွင်းမှုမှတ်တမ်းတွင် အခန်းကဏ္ဍ မှားနေသည်။1 အတွက် ထည့်သွင်းမှုမှတ်တမ်း ဖွဲ့စည်းပုံ မှားနေသည်။ထည့်သွင်းမှုမှတ်တမ်းတွင် 1 အတွက် ပိုင်ဆိုင်မှု ထပ်နေသည်။ထည့်သွင်းမှုမှတ်တမ်းက ဖတ်နိုင်သော သာမန်ဖိုင် မဟုတ်ပါ။ထည့်သွင်းမှု ပြတ်တောက်သွားသည်။ ရှိပြီးသား အက်ပ်ကို အစားမထိုးထားပါ။ထည့်သွင်းမှု ပြတ်တောက်သွားသည်။ ထပ်မစမ်းမီ ထည့်သွင်းထားသော ဖိုင်များနှင့် ထည့်သွင်းမှုမှတ်တမ်းများကို ဆက်သိမ်းထားပါ။ထည့်သွင်းမှု ပြတ်တောက်သွားသည်။ထည့်သွင်းထားသည့် ဖိုင်များ ရှိသော်လည်း ပိုင်ဆိုင်မှုမှတ်တမ်း မရှိပါ။ထည့်သွင်းထားသော ဂျာနယ်ပက်ကေ့ချ်ကို အခန်းကဏ္ဍ 1 က ပိုင်ဆိုင်သည်။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 တွင် သီးသန့် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း မရှိပါ။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 နှင့် ရည်ရွယ်ထားသော ထည့်သွင်းမှုမှတ်တမ်း မကိုက်ညီပါ။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 နှင့် ထည့်သွင်းဖိုင် မှတ်တမ်း မကိုက်ညီပါ။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 တွင် ထည့်သွင်းမှုမှတ်တမ်း အဆင့် မမှန်ပါ။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 တွင် ပိုင်ဆိုင်မှုမှတ်တမ်း မရှိပါ။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 တွင် မျှော်မှန်းထားခြင်းမရှိသော ဗိသုကာပုံစံ 2 ပါသည်။ထည့်သွင်းထားသော ပက်ကေ့ချ် အထောက်အထားက ရွေးထားသော 1 နှင့် မကိုက်ညီပါ။ထည့်သွင်းထားသော ပက်ကေ့ချ် 1 ဗားရှင်း 2 က ရွေးထားသော 3 ထက် ပိုသစ်သည်။1 အတွက် ထည့်သွင်းမှုအခြေအနေတွင် ပလက်ဖောင်း ထည့်သွင်းမှုမှတ်တမ်း မရှိပါ။ ထည့်သွင်းထားသည့် ဖိုင်များကို ဆက်သိမ်းထားပါ။ ပလက်ဖောင်းက ပိုင်ဆိုင်ကြောင်း အတည်မပြုနိုင်ပါ။ဤအပ်ဒိတ်အတွက် ထည့်သွင်းထားသည့် 1 အပ်ဒိတ် စိစစ်ကိရိယာကို အတည်မပြုနိုင်ပါ။အစိတ်အပိုင်း ရွေးချယ်မှု '1' မမှန်ပါ။အစိတ်အပိုင်း ရွေးချယ်မှု '1' မမှန်ပါ (မီနူး ကျော်ရန် 2 ကို သုံးပါ။ ရွေးချယ်စရာများ — 3)။ထည့်သွင်းရေးပရိုဂရမ် မူလလိပ်စာ မမှန်ပါ — 1loopback မူလလိပ်စာ မမှန်ပါ — 1ပလက်ဖောင်း ဗားရှင်း မမှန်ပါ — 1ဖြန့်ချိမှု လမ်းကြောင်း မမှန်ပါ — 11 ကို ထည့်သွင်းထားပြီးဖြစ်သည်။ အပ်ဒိတ်များကို အက်ပ်အတွင်း၌သာ လုပ်ဆောင်သည်။1 က သုံးနိုင်သည့် အက်ပ်ဖိုင်လမ်းညွှန် မဟုတ်ပါ။'1' သည် ရွေးချယ်စရာများထဲတွင် မပါပါ။
1 တွင် ရေးမရပါ။ အက်ပ်ကို ဒေါင်းလုဒ်လုပ်ပြီး 2 ဖြင့် ထိုနေရာသို့ ရွှေ့ပါ။ထည့်သွင်းမှုနှစ်ခု တစ်ပြိုင်နက် မလည်ပတ်စေရန် လိုသည်။ဒေါင်းလုဒ်တစ်ခုချင်း စစ်ဆေးရန် လိုသည်။ဒေါင်းလုဒ်တစ်ခုချင်း ဖြည်ရန် လိုသည်။1 မှ ထည့်သွင်းခဲ့ခြင်း မဟုတ်ပါ။၎င်း၏ လက်ရှိနေရာညွှန်းကို ဖတ်မရပါ။၎င်း၏ လက်ရှိနေရာညွှန်းသည် ၎င်းပိုင် ဖိုင်အဆင့်ဆင့်၏ အပြင်ဘက်ကို ညွှန်းသည်။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းတွင် လက်မှတ် စစ်ဆေးအတည်ပြုမှုကို ရေးမထားပါ။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းက မပံ့ပိုးသည့် schema ကို သုံးထားသည်။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းတွင် တစ်ခုတည်းသော 1 မရှိပါ။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းက ဖတ်နိုင်သောဖိုင် မဟုတ်ပါ။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းက ဖိုင်အဆင့်ဆင့်ဖြင့် ထည့်သွင်းမှုအတွက် မဟုတ်ပါ။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်း ကြီးလွန်းသည်။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းတွင် မမှန်သော ဗားရှင်းကို ရေးထားသည်။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းတွင် မပံ့ပိုးသော အခန်းကဏ္ဍ သို့မဟုတ် ကနဦး စီစဉ်သတ်မှတ်မှု အခြေအနေကို ရေးထားသည်။၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းတွင် ဖြန့်ချိမှု လမ်းကြောင်း မရေးထားပါ။၎င်း၏ ဂျာနယ်ကွန်မန်းက ထည့်သွင်းမှုမှတ်တမ်းပါ ဗားရှင်းကို မပြပါ။၎င်း၏ ဂျာနယ်ကွန်မန်း မရှိပါ။၎င်း၏ ဗားရှင်း ဖိုင်လမ်းညွှန် သို့မဟုတ် လက်ရှိနေရာညွှန်း မရှိပါ။ဂျာနယ် စစ်ဆေးပေါင်းလဒ် တွဲဖိုင်ဂျာနယ် စစ်ဆေးပေါင်းလဒ် တွဲဖိုင်က ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဂျာနယ် စစ်ဆေးပေါင်းလဒ် တွဲဖိုင် မမှန်ပါ (1)။ဂျာနယ် စစ်ဆေးပေါင်းလဒ် တွဲဖိုင်တွင် လိုအပ်သော ဖိုင် 1 မပါပါ။ဂျာနယ်ကို စနစ်တကျ ဖြုတ်ခြင်း မအောင်မြင်ပါ။ဂျာနယ်ကွန်မန်းက ၎င်းပိုင် ဖိုင်အဆင့်ဆင့်နှင့် မကိုက်ညီပါ။ဂျာနယ်၏ လက်ရှိနေရာညွှန်းကို ပိုင်ဆိုင်ထားခြင်း မရှိပါ။ဂျာနယ်၏ လက်ရှိနေရာညွှန်းကို ဖတ်မရပါ။ဂျာနယ်၏ လက်ရှိနေရာညွှန်းက ၎င်းပိုင် ဖိုင်အဆင့်ဆင့်၏ အပြင်ဘက်ကို ညွှန်းသည်။ဂျာနယ်၏ လက်ရှိညွှန်းထားသော နေရာ မရှိပါ။ဂျာနယ် ထည့်သွင်းမှုမှတ်တမ်းက ထည့်သွင်းထားမှု အခြေအနေနှင့် မကိုက်ညီပါ။ဂျာနယ် ထည့်သွင်းမှု မပြီးပါ။ အထက်ပါ ရလဒ်ကို ကြည့်ပါ။ဂျာနယ် ဖွင့်ပေးသည့် ပရိုဂရမ်က ထည့်သွင်းထားမှု အခြေအနေနှင့် မကိုက်ညီပါ။ဂျာနယ် ဖွင့်ပေးသည့် ပရိုဂရမ် ဗားရှင်းက ၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။ဂျာနယ်အတွက် အနည်းဆုံး စတင်ပြင်ဆင်မှု ပြင်ဆင်ချက်အဆင့် မမှန်ပါ။ဂျာနယ် native ဖိုင်စာရင်းက ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဂျာနယ် native အထောက်အထားက ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဂျာနယ် native မန်နီဖက်စ်ဖိုင်ဂျာနယ် native မန်နီဖက်စ်ဖိုင် မမှန်ပါ (1)။ဂျာနယ် native မန်နီဖက်စ်ဖိုင်တွင် 1 မပါပါ။ဂျာနယ် native မန်နီဖက်စ်ဖိုင်တွင် လိုအပ်သော ဖိုင် 1 မပါပါ။ဂျာနယ် native လက်မှတ်ဂျာနယ် ထည့်သွင်းဖိုင်များတွင် မပံ့ပိုးသော သင်္ကေတလင့်ခ် ပါသည်။ဂျာနယ် ဖြန့်ချိမှု commit မမှန်ပါ။ဂျာနယ် ဖြန့်ချိမှု အကွက် 1 က ရွေးထားသည့် ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဂျာနယ် ဖြန့်ချိမှု အထောက်အထားက ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။ဂျာနယ် ဖြန့်ချိမှု lock ဖိုင်၏ digest မမှန်ပါ။ဂျာနယ် ဖြန့်ချိမှု မက်တာဒေတာဂျာနယ် ဖြန့်ချိမှု မက်တာဒေတာ မမှန်ပါ (1)။ဂျာနယ်အတွက် ရွေးထားသော ဖိုင်အမည်က ထုတ်လုပ်သည့် လမ်းကြောင်းနှင့် မကိုက်ညီပါ။ဂျာနယ်အတွက် ရွေးထားသော လမ်းကြောင်း မမှန်ပါ။ဂျာနယ် ကနဦး စီစဉ်သတ်မှတ်မှု မပြီးပါ။ အထက်ပါ ရလဒ်ကို ကြည့်ပါ။ ပြဿနာကို ပြင်ပြီးလျှင် တူညီသည့် 1 ကွန်မန်းကို ထပ်သုံးပါ။ မော်ဒယ် ထည့်သွင်းမှု မပြီးပါက 2 3 ကို ဦးစွာ သုံးပါ။  - journal: solstone ဂျာနယ် (အခန်းကဏ္ဍ: journal/cli၊ ဗားရှင်း: 1)
ဂျာနယ်က ဘရောက်ဇာထဲတွင် ဖွင့်မည်။ သီးခြားဝင်းဒိုးအတွက် ဒက်စတော့ လိုင်ဘရီများ ထည့်သွင်းရန် 1 ကို သုံးပါ။ဂျာနယ်က ဘရောက်ဇာထဲတွင် ဖွင့်မည်။ ဤကွန်ပျူတာတွင် ဂျာနယ်ဝင်းဒိုး သုံးရန် AppArmor ပရိုဖိုင်ပါသည့် solstone ဒက်စတော့ စနစ်ပက်ကေ့ချ်ကို ထည့်သွင်းပါ။နောက်ဆုံး ပလက်ဖောင်း ဗားရှင်း မမှန်ပါ။နောက်ဆုံး ဗားရှင်းအတွက် တုံ့ပြန်ချက် ဖွဲ့စည်းပုံ မှားနေသည်။macos က ဒေါင်းလုဒ်လုပ်ထားသော 1 ကို လက်မခံပါ။macos က ဒေါင်းလုဒ်လုပ်ထားသော 1 ဒစ်ခ်ပုံရိပ်ကို လက်မခံပါ။macos က ထည့်သွင်းထားသော 1 ကို လက်မခံပါ။macos ဗားရှင်းကို မသိရပါ။macos ဗားရှင်း 1 ကို မပံ့ပိုးပါ။မန်နီဖက်စ်ဖိုင်၏ ကတ်တလောက် အညွှန်းက တောင်းဆိုထားသော အညွှန်းနှင့် မကိုက်ညီပါ။မန်နီဖက်စ်ဖိုင်၏ 1 က ခွင့်ပြုထားသည့် ဂဏန်းအရေအတွက်ထက် ကျော်နေသည်။မန်နီဖက်စ်ဖိုင်၏ 1 မမှန်ပါ။မန်နီဖက်စ်ဖိုင်တွင် ကီးများ ထပ်နေသည် (1)။မန်နီဖက်စ်ဖိုင်တွင် လိုအပ်သော အကွက် 1 မပါပါ။မန်နီဖက်စ်ဖိုင်၏ ဖြန့်ချိမှု လမ်းကြောင်းက တောင်းဆိုထားသော လမ်းကြောင်းနှင့် မကိုက်ညီပါ။မန်နီဖက်စ်ဖိုင်၏ ဖြန့်ချိမှု လမ်းကြောင်း မမှန်ပါ။မန်နီဖက်စ်ဖိုင်တွင် သတ်မှတ်ထားသော ထည့်သွင်းရေးပရိုဂရမ်၏ အနည်းဆုံး ပြင်ဆင်ချက်အဆင့် မမှန်ပါ။မန်နီဖက်စ်ဖိုင်၏ ပလက်ဖောင်း ကီး ID က အတွင်းထည့်ထားသည့် pin နှင့် မကိုက်ညီပါ။မန်နီဖက်စ်ဖိုင်၏ ပလက်ဖောင်း ကီး ID မမှန်ပါ။မန်နီဖက်စ်ဖိုင်၏ ပလက်ဖောင်း ဗားရှင်းက တောင်းဆိုထားသော အညွှန်းနှင့် မကိုက်ညီပါ။မန်နီဖက်စ်ဖိုင်၏ ပလက်ဖောင်း ဗားရှင်း မမှန်ပါ။မန်နီဖက်စ်ဖိုင်၏ ပရိုတိုကော ဗားရှင်းသည် 1 ဖြစ်ရမည်။RFC 8785 ခွင့်ပြုထားသည့် schema များကို ဖတ်သည့် ပရိုဂရမ်က မန်နီဖက်စ်ဖိုင်ကို လက်မခံပါ (1)။မန်နီဖက်စ်ဖိုင်အတွက် ထည့်သွင်းရေးပရိုဂရမ် ပြင်ဆင်ချက်အဆင့် အနည်းဆုံး 1 လိုသည် (လက်ရှိအဆင့်မှာ 2)။စစ်ဆေးအတည်ပြုနေစဉ် 1 ကို မသုံးနိုင်တော့ပါ။ ထည့်သွင်းရေးပရိုဂရမ်ကို ထပ်သုံးပါ။solstone for tmux ကို solstone အက်ပ်ထဲ ရွှေ့မည်လား။ 1 သို့မဟုတ် 2 ဖြေပါ: 2 မှ အဆင့်ဆင့် လိပ်စာလွှဲခြင်း သို့မဟုတ် 200 မဟုတ်သည့် ကုဒ် (1) ရရှိသည်။ဒက်စတော့ အစိတ်အပိုင်းအတွက် native ယုံကြည်ရင်းမြစ် 1 '2' က မျှော်မှန်းထားသော pin '3:4' နှင့် မကိုက်ညီပါ။4 အစိတ်အပိုင်းအတွက် native ယုံကြည်ရင်းမြစ် 1 '2' က မျှော်မှန်းထားသော pin '3' နှင့် မကိုက်ညီပါ။1 အတွက် တန်ဖိုး လိုသည်။1 အတွက် တန်ဖိုး လိုသည်။ 2 ကို ကြည့်ပါ။1 အတွက် ဖိုင်လမ်းညွှန် လမ်းကြောင်းအပြည့်အစုံ လိုသည်။1 2 အတွက် လိုအပ်သည့် 3 ကို ရှာမတွေ့ပါ။ ဘာကိုမျှ မပြောင်းထားပါ။ ပြင်ရန် 4 ကို ချန်ခဲ့ပါ။ ထည့်သွင်းရေးပရိုဂရမ်က မူလ ဖိုင်အဆင့်ဆင့် လမ်းကြောင်းကို သုံးမည်။တို့ကိုနောက်တစ်ဆင့် — အက်ပ်မီနူးမှ solstone ကို ဖွင့်ပါ။ ၎င်း၏ ဂျာနယ်တဘ်က ဤကွန်ပျူတာရှိ ဂျာနယ်ကို ရှာပေးသည် သို့မဟုတ် အခြားကွန်ပျူတာရှိ ဂျာနယ်မှ တွဲချိတ်လင့်ခ်ကို လက်ခံသည်။အစိတ်အပိုင်း မရွေးထားပါ။အစိတ်အပိုင်း မရွေးထားပါ (မီနူး ကျော်ရန် 1 ကို သုံးပါ။ ရွေးချယ်စရာများ — 2)။အဆင့်မြှင့်ရန် ထည့်သွင်းထားသည့် အစိတ်အပိုင်း မတွေ့ပါ။2 နှင့် 3 11။ ဂျာနယ်ထဲမှ ဘာကိုမျှ မဖယ်ရှားထားပါ။ 2 တူညီသည့် 3 ကွန်မန်းကို ထပ်သုံးပါ။ ဂျာနယ် ထည့်သွင်းမှုကို အပြီးသတ်ပေးမည်။အသိပေးချက် — 1အသိပေးချက် — 1 ထည့်သွင်းပြီးသော်လည်း ၎င်း၏ ဒစ်ခ်ပုံရိပ်ကို ချိတ်တင်ထားဆဲ ဖြစ်သည်။အက်ပ်ထဲတွင် မဖွင့်မချင်း solstone အက်ပ်က ဤကွန်ပျူတာရှိ မျက်နှာပြင်၊ အသံနှင့် ဒက်စတော့ အသုံးပြုမှုကို လက်မခံပါ။အထက်ပါ ပြဿနာကို ပြင်ပြီးလျှင်အထက်ပါ ပြဿနာကို ပြင်ပြီးလျှင်solstone ကို ဒေါင်းလုဒ်လုပ်ရန် ၎င်းတို့အနက် တစ်ခု လိုသည်။1 လည်ပတ်စနစ်ကို solstone က မပံ့ပိုးပါ။သို့မဟုတ် အက်ပ်မီနူးမှ solstone ကို ဖွင့်ပါ။ ၎င်း၏ ဂျာနယ်တဘ်က ဂျာနယ်ကို ရှာပေးပြီး တစ်ချက်နှိပ်ရုံဖြင့် ချိတ်ဆက်သည်။မူလလိပ်စာကို ခွင့်မပြုထားပါ — 1ပက်ကေ့ချ် ကွန်မန်းကို အသုံးမပြုမီ အတည်ပြုချက် လိုသည်။ပက်ကေ့ချ် ကွန်မန်း အစီအစဉ်ကို သုံးမရပါ။ပက်ကေ့ချ် ကွန်မန်းကို အတည်မပြုခဲ့ပါ။1 အတွက် ထည့်သွင်းဖိုင် မှတ်တမ်းကို ပက်ကေ့ချ် ဒေတာဘေ့စ်က အတည်မပြုပါ။1 အတွက် ပက်ကေ့ချ် ဒေတာဘေ့စ် အထောက်အထားက ၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။အကူပရိုဂရမ်က ပက်ကေ့ချ် 1 အတွက် အစီအစဉ် မပြုလုပ်နိုင်ပါ။ပက်ကေ့ချ် အကူပရိုဂရမ်၏ PING မအောင်မြင်ပါ။1 တွင် ပက်ကေ့ချ် အကူပရိုဂရမ် script ကို ရှာမတွေ့ပါ။1 အတွက် ပက်ကေ့ချ် အထောက်အထား ဖွဲ့စည်းပုံ မှားနေသည်။ပက်ကေ့ချ် လုပ်ဆောင်ချက်များအတွက် 1 ခွင့် လိုသည်။ 2 ကို သုံးပြီး ထပ်စမ်းပါ သို့မဟုတ် ဖိုင်အဆင့်ဆင့် လမ်းကြောင်းကို သုံးပါ။ပက်ကေ့ချ် လုပ်ဆောင်ချက်များအတွက် 1 လိုသည်။ ထည့်သွင်းပါ သို့မဟုတ် ဖိုင်အဆင့်ဆင့် လမ်းကြောင်းကို သုံးပါ။ပက်ကေ့ချ်ပိုင် ဂျာနယ် ဖွင့်ပေးသည့် ပရိုဂရမ်ကို သုံးမရပါ။ပက်ကေ့ချ်ပိုင် ဖွင့်ပေးသည့် ပရိုဂရမ် 1 ကို သုံးမရပါ။ပက်ကေ့ချ် မေးမြန်းချက်မှ မပံ့ပိုးသော အခြေအနေကို ပြန်ပေးသည်။ပက်ကေ့ချ် မေးမြန်းချက်မှ မရှိကြောင်း ဖွဲ့စည်းပုံမမှန်သည့် တုံ့ပြန်ချက် ပြန်ပေးသည်။ပက်ကေ့ချ် မေးမြန်းချက်မှ ဖွဲ့စည်းပုံမမှန်သော အထောက်အထားကို ပြန်ပေးသည်။ပက်ကေ့ချ် မေးမြန်းချက်မှ ဖွဲ့စည်းပုံမမှန်သော ရလဒ်ကို ပြန်ပေးသည်။1 အတွက် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းက ဤစက်၏ လမ်းကြောင်းနှင့် မကိုက်ညီပါ။1 အတွက် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း ဖွဲ့စည်းပုံ မှားနေသည်။1 အတွက် ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းကို ပက်ကေ့ချ် ဒေတာဘေ့စ်က အတည်မပြုပါ။ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်းက ဖတ်နိုင်သော သာမန်ဖိုင် မဟုတ်ပါ။ပက်ကေ့ချ် 1 ကို ထည့်သွင်းထားဆဲ ဖြစ်သည်။ပက်ကေ့ချ် လမ်းကြောင်းအတွက် 1 လိုသည်။ ထည့်သွင်းပါ သို့မဟုတ် ဖိုင်အဆင့်ဆင့် လမ်းကြောင်းကို သုံးပါ။1 အတွက် ပက်ကေ့ချ် အခြေအနေတွင် ပိုင်ဆိုင်မှုမှတ်တမ်း မရှိပါ။1 အတွက် ပက်ကေ့ချ် အခြေအနေကို 2 ဖြင့် စစ်ဆေးရန် လိုသည်။1 အတွက် ထည့်သွင်းဖိုင်များ၏ ဖိုင်လမ်းညွှန်ကို ပိုင်ဆိုင်ထားခြင်း မရှိပါ။ပလက်ဖောင်း ကတ်တလောက်ပလက်ဖောင်း လက်မှတ်ကြိုကြည့်မှု ပြီးပြီ။ ဘာကိုမျှ မပြောင်းထားပါ။ကြိုကြည့်မှု ပြီးပြီ။ ဘာကိုမျှ မပြောင်းထားပါ။ထုတ်လုပ်ရေး ထည့်သွင်းရေးပရိုဂရမ်၏ မူလလိပ်စာသည် 1 ဖြစ်ရမည်။အများသုံး လမ်းကြောင်း 1 ရှိသော်လည်း ပလက်ဖောင်းက စီမံထားသည့် သင်္ကေတလင့်ခ် မဟုတ်ပါ။1 အတွက် အများသုံးနေရာညွှန်းက ၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။1။ ပြန်လည်ရယူမှု မပြီးသေးပါ။ စစ်ဆေးရန် ထည့်သွင်းဖိုင်များနှင့် ထည့်သွင်းမှုမှတ်တမ်းများကို ဆက်သိမ်းထားပါ။1 မှ လိပ်စာလွှဲသည့် တုံ့ပြန်ချက်တွင် Location ခေါင်းစီး မပါပါ။လိပ်စာလွှဲရာတွင် လိပ်စာစနစ် သို့မဟုတ် authority ပြောင်းခြင်းကို ခွင့်မပြုပါ။1 နှင့် 2 နေရာတွင် ဤကွန်ပျူတာ၏ 3 ဝင်ရောက်မည့်အမည်နှင့် လိပ်စာကို အစားထိုးပြီး ထိုတာမီနယ်ကို ဖွင့်ထားပါ။ ဒုတိယ ပေါ့တ်က ဤကွန်ပျူတာရှိ အေးဂျင့်ကို အခြားကွန်ပျူတာ၏ ဘရောက်ဇာမှ ချိတ်ဆက်မှု အပြီးသတ်နိုင်စေသည်။1 နှင့် 2 နေရာတွင် ဤကွန်ပျူတာ၏ 3 ဝင်ရောက်မည့်အမည်နှင့် လိပ်စာကို အစားထိုးပါ။ ထိုတာမီနယ်ကို ဖွင့်ထားပြီး အခြားကွန်ပျူတာတွင် 45 ကို ဖွင့်ပါ။ ဒုတိယ ပေါ့တ်က ဤကွန်ပျူတာရှိ အေးဂျင့်ကို ထိုဘရောက်ဇာမှ ချိတ်ဆက်မှု အပြီးသတ်နိုင်စေသည်။1 တုံ့ပြန်ချက်က 2 ဘိုက်ထက် ကျော်နေသည်။ပက်ကေ့ချ် ပိုင်ဆိုင်မှုကို သိရှိရန် 1 လိုသည်။ယခုယခုsolstone ကို သုံးမည့် အကောင့်ဖြင့် ထည့်သွင်းရေးပရိုဂရမ်ကို သုံးပါ သို့မဟုတ် 1 ကို ထည့်ပေးပြီး ထိုအကောင့်ဖြင့် ဝန်ဆောင်မှုများ စီစဉ်သတ်မှတ်ပါ။တူညီသည့် 1 ကွန်မန်းကို ထပ်သုံးပါ။ဤပက်ကေ့ချ် ကွန်မန်းကို သုံးမည်လား။ 1 သို့မဟုတ် 2 ဖြေပါ။schema 1 မန်နီဖက်စ်ဖိုင်တွင် 1 မပါရပါ။schema 2 မန်နီဖက်စ်ဖိုင်တွင် 1 မပါပါ။schema 2 မန်နီဖက်စ်ဖိုင် ဗားရှင်းသည် components.journal.version နှင့် တူရမည်။1-3 ရွေးပါ သို့မဟုတ် ဂျာနယ်အက်ပ်သာ လိုပါက 1 နှိပ်ပါ: အစိတ်အပိုင်းများကို နံပါတ် (1-3) ဖြင့် ရွေးပါ သို့မဟုတ် ဂျာနယ်သာ လိုပါက 1 နှိပ်ပါ: အစိတ်အပိုင်းများကို နံပါတ် (1-4) ဖြင့် ရွေးပါ သို့မဟုတ် ဂျာနယ်သာ လိုပါက 1 နှိပ်ပါ: ရွေးထားသော ဘိုင်နရီကို 1 ဝန်ဆောင်မှု ဖယ်ရှားရန် သုံးမရပါ။ရွေးထားသည့် အစိတ်အပိုင်းများကို ဖြုတ်ပြီး။ရွေးထားသည့် mac အက်ပ်များကို ထည့်သွင်းပြီး။ ကနဦး စီစဉ်သတ်မှတ်မှု အပြီးသတ်ရန်နှင့် အပ်ဒိတ်များ ရယူရန် အက်ပ်များကို ဖွင့်ပါ။1 ဝန်ဆောင်မှု လုပ်ဆောင်ချက် မအောင်မြင်ပါ။ အထက်ပါ ပြဿနာ စစ်ဆေးချက်များကို ကြည့်ပါ။1 အတွက် ဝန်ဆောင်မှု ဖယ်ရှားခြင်း မအောင်မြင်ပါ။ဝန်ဆောင်မှု စီစဉ်သတ်မှတ်ခြင်းနှင့် စတင်ခြင်းကို ကျော်ခဲ့သည် (1)။2 အတွက် 1 မကိုက်ညီပါ (မျှော်မှန်းတန်ဖိုး 3၊ ရရှိတန်ဖိုး 4)။
linux အတွက် solstone:

mac အတွက် solstone:
solstone for tmux ကို solstone အက်ပ်ထဲသို့ ရွှေ့မရခဲ့ပါ။ မူလနေရာတွင်သာ ချန်ထားခဲ့သည်။solstone for tmux ကို မရွှေ့ရသေးပါ။ နောက်ပိုင်းတွင် အဆင့်မြှင့်တင်မှုကို ထပ်လုပ်ပါ။solstone for tmux ကို ဆက်ထားခဲ့သည်။ ရွှေ့ပြောင်းမှုကို ခွင့်မပြုခဲ့ပါ။solstone for tmux ကို solstone အက်ပ်ထဲသို့ ရွှေ့ပြီးသော်လည်း ထည့်သွင်းမှုအဟောင်းကို ဖယ်ရှားမရခဲ့ပါ။solstone for tmux ကို မရွှေ့ထားပါ။ လိုအပ်သည့် ဆက်တင်တစ်ခုကို သိမ်းမရပါ။solstone for tmux ကို solstone အက်ပ်ထဲ မရွှေ့ထားပါ။ ရွှေ့ရန် ဤထည့်သွင်းရေးပရိုဂရမ်ကို ပုံမှန်အကောင့်ဖြင့် သုံးပါ။ root အဖြစ် မသုံးပါနှင့်။solstone for tmux ကို solstone အက်ပ်ထဲ မရွှေ့ထားပါ။ ဤကွန်ပျူတာတွင် ထိုသို့ ရွှေ့မရသေးပါ။solstone for tmux ကို solstone အက်ပ်ထဲ မရွှေ့ထားပါ။ 12 ကို ဖန်တီးမရပါ။macos တွင် solstone အတွက် Apple Silicon လိုသည်။solstone ပလက်ဖောင်း ကတ်တလောက်:
solstone အတွက် macos 15 သို့မဟုတ် နောက်ပိုင်းဗားရှင်း လိုသည်။1 အထောက်အထား စစ်ဆေးမှု မအောင်မြင်ပါ။တာမီနယ်သည် solstone အက်ပ်၏ အစိတ်အပိုင်း ဖြစ်သည်။ desktop ကို ရွေးပါ။စမ်းသပ်မှုအတွက် ပြင်ဆင်ထားသည့် နေရာက ပက်ကေ့ချ် ထည့်သွင်းမှုမှတ်တမ်း၏ အထွေထွေပြန်လည်ပြင်ဆင်မှုကို မအောင်မြင်စေခဲ့သည်။ထိုရွေးချယ်စရာက linux တွင် ထည့်သွင်းရာ၌သာ သက်ဆိုင်သည်။ဘရောက်ဇာ ဖွင့်မရပါ။ အထက်ပါ ကနဦး စီစဉ်သတ်မှတ်မှု လင့်ခ်ကို ဖွင့်ပါ။ဘရောက်ဇာ ဖွင့်မရပါ။ အထက်ပါ ကွန်မန်းကို သုံးပါ။1 အတွက် ဒက်စတော့ အက်ပ် မရနိုင်ပါ။ဒေါင်းလုဒ်လုပ်ထားသော 1 ၏ ကုဒ်လက်မှတ် မမှန်ပါ။ဒေါင်းလုဒ်လုပ်ထားသော 1 ၏ bundle သတ်မှတ်အမှတ်အသား မှားနေသည်။ဒေါင်းလုဒ်လုပ်ထားသော 1 ၏ လက်မှတ်ထိုးသည့်အဖွဲ့ မှားနေသည်။ဒေါင်းလုဒ်လုပ်ထားသော 1 ၏ လက်မှတ်ထိုး အထောက်အထားကို ဖတ်မရပါ။ဒေါင်းလုဒ်လုပ်ထားသော 1 ဒစ်ခ်ပုံရိပ်၏ လက်မှတ် မမှန်ပါ။1 ပက်ကေ့ချ်က ထည့်သွင်းခဲ့သော ဖိုင်များသည် လက်မှတ်ထိုးထားသည့် ဖြန့်ချိမှု၏ ဖိုင်များ မဟုတ်ပါ။ထည့်သွင်းထားသော 1 ၏ ကုဒ်လက်မှတ် မမှန်ပါ။ထည့်သွင်းထားသော 1 ၏ bundle သတ်မှတ်အမှတ်အသား မှားနေသည်။ထည့်သွင်းထားသော 1 ၏ လက်မှတ်ထိုးသည့်အဖွဲ့ မှားနေသည်။ထည့်သွင်းထားသော 1 ၏ လက်မှတ်ထိုး အထောက်အထားကို ဖတ်မရပါ။1 ရှိ ဂျာနယ်ကို မည်သည့်အရာဖြစ်ကြောင်း မသိနိုင်သဖြင့် ဤထည့်သွင်းရေးပရိုဂရမ်က လွှဲမယူခဲ့ပါ — 2။ ဘာကိုမျှ မပြောင်းထားပါ။ အကူအညီကို 3 တွင် ကြည့်ပါ။1 ရှိ ဂျာနယ်က 2 ဖြန့်ချိမှု လမ်းကြောင်းကို သုံးသည်။ ထိုလမ်းကြောင်းအတိုင်း ဆက်သုံးရန် 3 4 ဖြင့် တူညီသည့် ကွန်မန်းကို ထပ်သုံးပါ။ ဘာကိုမျှ မပြောင်းထားပါ။1 ရှိ ဂျာနယ်ကို 2 အဖြစ် ထည့်သွင်းထားသည်။ အပ်ဒိတ်လုပ်ရန် 3 4 ဖြင့် တူညီသည့် ကွန်မန်းကို ထပ်သုံးပါ။ ဘာကိုမျှ မပြောင်းထားပါ။1 ရှိ ဂျာနယ်ကို ဂျာနယ်၏ ကိုယ်ပိုင် ထည့်သွင်းရေးပရိုဂရမ်က ထည့်သွင်းခဲ့သည်။ ဤထည့်သွင်းရေးပရိုဂရမ်ဖြင့် ဖြုတ်ရန် 2 ဖြင့် ဦးစွာ သုံးပါ။ ထိုနေရာ၌ပင် ဂျာနယ်ကို လွှဲယူပေးမည်။ ပြီးလျှင် ဖြုတ်ပါ။ ဘာကိုမျှ မပြောင်းထားပါ။1။ ဂျာနယ် ထည့်သွင်းပြီး သုံးနိုင်ပြီ။ ဤထည့်သွင်းရေးပရိုဂရမ်က ထည့်သွင်းပြီးကြောင်း မှတ်သားမရပါ။ အထက်ပါ ပြဿနာကို ပြင်ပြီးလျှင် မှတ်သားရန် တူညီသည့် 2 ကွန်မန်းကို ထပ်သုံးပါ။Journal ထည့်သွင်းရေးပရိုဂရမ်က ရှိပြီးသား ဖိုင်များကို စစ်ဆေးအတည်မပြုခဲ့ပါ။ဂျာနယ် ထည့်သွင်းပြီးသော်လည်း ၎င်း၏ မော်ဒယ် ထည့်သွင်းမှု မပြီးပါ။ ဂျာနယ်ထဲမှ ဘာကိုမျှ မဖယ်ရှားထားပါ။ အပြီးသတ်ရန် 1 2 ကို သုံးပြီးနောက် 31။ ဂျာနယ် ထည့်သွင်းမထားသဖြင့် 2 တူညီသည့် 3 ကွန်မန်းကို ထပ်သုံးပါ။mac အက်ပ် ထည့်သွင်းရေးပရိုဂရမ်က အက်ပ်များကို မဖယ်ရှားပါ။mac အက်ပ် ထည့်သွင်းရေးပရိုဂရမ်က လက်ရှိ ဖြန့်ချိမှု လမ်းကြောင်းကို သုံးသည်။mac အက်ပ်များက အလိုအလျောက် အပ်ဒိတ်လုပ်သည်။ အပ်ဒိတ်လုပ်ရန် အက်ပ်တစ်ခုချင်းကို ဖွင့်ပါ။mac ဒေါင်းလုဒ်၏ လိပ်စာလွှဲချက် ဖွဲ့စည်းပုံ မှားနေသည်။mac ဒေါင်းလုဒ်က ခွင့်ပြုထားသည့် ဖြန့်ချိမှု လမ်းကြောင်း၏ အပြင်ဘက်ကို လိပ်စာလွှဲခဲ့သည်။ပက်ကေ့ချ် ဒေတာဘေ့စ်က 1 ပက်ကေ့ချ်အတွက် ဖိုင်မဟုတ်သည့် အရာတစ်ခုကို စာရင်းပြသည် — 2။12 ပက်ကေ့ချ်က လက်မှတ်ထိုးထားသည့် ဖြန့်ချိမှုနှင့် မကိုက်ညီပါ။ဤကွန်ပျူတာရှိ 1 ပက်ကေ့ချ်က 2 အတွက်ဖြစ်ပြီး ဤဖြန့်ချိမှုက 3 အတွက် ဖြစ်သည်။ဤကွန်ပျူတာရှိ 1 ပက်ကေ့ချ် 2 က ဤဖြန့်ချိမှုထက် ပိုသစ်သည်။ဤကွန်ပျူတာရှိ 1 ပက်ကေ့ချ် ထည့်သွင်းမှု မပြီးသေးပါ။ 2 ဖြင့် ဦးစွာ စစ်ဆေးပါ။ဤကွန်ပျူတာရှိ 1 ပက်ကေ့ချ်ကို ယခု ဤထည့်သွင်းရေးပရိုဂရမ်ဖြင့် အပ်ဒိတ်လုပ်သည်။လိုအပ်သော လိုင်ဘရီများ ထည့်သွင်းမထားသဖြင့် ဤကွန်ပျူတာတွင် solstone အက်ပ် စတင်မရသေးပါ1။ 2 ဖြင့် လိုင်ဘရီများကို ထည့်သွင်းပြီး တူညီသည့် ကွန်မန်းကို ထပ်သုံးပါ။solstone အက်ပ်က solstone for tmux ကို လွှဲယူမရပါ — 1solstone အက်ပ်က solstone for tmux ကို လွှဲယူမရပါ (ထွက်ကုဒ် 1)။၎င်းရွေးသော ဗားရှင်းက ၎င်း၏ ထည့်သွင်းမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။၎င်းရွေးသော ဗားရှင်းက ၎င်း၏ ဖြန့်ချိမှုမှတ်တမ်းနှင့် မကိုက်ညီပါ။၎င်းရွေးသော ဗားရှင်းတွင် digest မှတ်တမ်း မမှန်ပါ။၎င်းရွေးသော ဗားရှင်းတွင် 1 မှတ်တမ်း မရှိပါ။၎င်းရွေးသော ဗားရှင်းက တကယ့် ဖိုင်လမ်းညွှန် မဟုတ်ပါ။ပြီးလျှင် အက်ပ်မီနူးမှ solstone ကို ဖွင့်ပါ။ ၎င်း၏ ဂျာနယ်တဘ်က ဂျာနယ်ကို ရှာပေးပြီး တစ်ချက်နှိပ်ရုံဖြင့် ချိတ်ဆက်သည်။ပြီးလျှင် ဤကွန်ပျူတာတွင် 1 2 ကို သုံးပါ။ ပြပေးသည့် လင့်ခ်ကို တစ်မိနစ်အတွင်း အခြားကွန်ပျူတာတွင် ဖွင့်ပါ။ဤကွန်ပျူတာရှိ 1 တွင် ဂျာနယ်၏ ကိုယ်ပိုင် ထည့်သွင်းရေးပရိုဂရမ်ဖြင့် ထည့်သွင်းထားသော ဒုတိယဂျာနယ် ရှိသည်။ ထို့ကြောင့် ဤထည့်သွင်းရေးပရိုဂရမ်က နှစ်ခုလုံးကို မပြောင်းပါ။ ဘာကိုမျှ မပြောင်းထားပါ။ အကူအညီကို 2 တွင် ကြည့်ပါ။1။ ဤထည့်သွင်းရေးပရိုဂရမ်က 2 တွင် ထည့်သွင်းမှုမှတ်တမ်းကို ပြန်ထားမရပါ။1 ဤထည့်သွင်းရေးပရိုဂရမ်က လွှဲမယူခဲ့ပါ။ ဘာကိုမျှ မပြောင်းထားပါ။1။ ဤထည့်သွင်းရေးပရိုဂရမ်က ဂျာနယ်ကို လွှဲမယူခဲ့ပါ။ 2 တွင် ယခင်အတိုင်း အလုပ်လုပ်သည်။ 3 တူညီသည့် 4 ကွန်မန်းကို သုံးပြီး ထပ်စမ်းပါ။solstone အက်ပ်ကို ထည့်သွင်းပြီး solstone for tmux ကို ထိုအက်ပ်ထဲ ရွှေ့ကာ solstone for tmux ကို ဖယ်ရှားမည်။ စောင့်နေဆဲ အရာများက solstone အက်ပ်မှတစ်ဆင့် ဂျာနယ်ထဲ ဝင်မည်။ မဝင်နိုင်သည့် အရာများ ဤကွန်ပျူတာတွင် ကျန်မည်။solstone for tmux ကို solstone အက်ပ်ထဲ ရွှေ့ပြီး solstone for tmux ကို ဖယ်ရှားမည်။ စောင့်နေဆဲ အရာများက solstone အက်ပ်မှတစ်ဆင့် ဂျာနယ်ထဲ ဝင်မည်။ မဝင်နိုင်သည့် အရာများ ဤကွန်ပျူတာတွင် ကျန်မည်။ solstone အက်ပ်ကို တွဲမချိတ်ရသေးလျှင် solstone for tmux သုံးနေသည့် ဂျာနယ်နှင့် တွဲချိတ်မည်။ဤဖြန့်ချိမှုဖြင့် ထည့်သွင်းထားသည့် ဂျာနယ်ပရိုဂရမ်ကို စစ်ဆေးအတည်ပြုမရပါ။ လက်ရှိ ထည့်သွင်းမှုကို စစ်ဆေးအတည်ပြုရန် 1 မှ ဂျာနယ် ထည့်သွင်းရေးပရိုဂရမ်ကို သုံးပါ။ ထည့်သွင်းမှုမှတ်တမ်းမှ ထည့်သွင်းထားသည့် လမ်းကြောင်းရှေ့ဆက်၊ အခန်းကဏ္ဍနှင့် ဂျာနယ်ဗားရှင်းကို ထည့်ပေးပါ။ဤဖြန့်ချိမှုတွင် 1 ပက်ကေ့ချ်အတွက် ဖိုင်စာရင်း မရှိပါ။ဤဖြန့်ချိမှု၏ 1 ပက်ကေ့ချ်အတွက် ဖိုင်စာရင်းကို သုံးမရပါ။Tmux ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်၏ digest မမှန်ပါ။Tmux ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်၏ အဖွဲ့ဝင်တွင် 1 မပါပါ။Tmux ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်များ၏ array မမှန်ပါ။tmux စစ်ဆေးပေါင်းလဒ် မန်နီဖက်စ်ဖိုင်Tmux စစ်ဆေးပေါင်းလဒ် မန်နီဖက်စ်ဖိုင် မမှန်ပါ (1)။Tmux စစ်ဆေးပေါင်းလဒ် မန်နီဖက်စ်ဖိုင်တွင် 1 မပါပါ။tmux စစ်ဆေးပေါင်းလဒ် လက်မှတ်Tmux လည်ပတ်နိုင်သည့်ဖိုင်၏ digest မမှန်ပါ။Tmux လည်ပတ်နိုင်သည့်ဖိုင်၏ အထောက်အထားက ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။Tmux native အထောက်အထားက ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။Tmux အတွက် ရွေးထားသော ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်၏ digest က လက်မှတ်ထိုးထားသည့် စစ်ဆေးပေါင်းလဒ်များနှင့် မကိုက်ညီပါ။Tmux အတွက် ရွေးထားသော ဖိုင်အမည်က ထုတ်လုပ်သည့် လမ်းကြောင်းနှင့် မကိုက်ညီပါ။Tmux အတွက် ရွေးထားသော လမ်းကြောင်း မမှန်ပါ။  - tmux: solstone Tmux ပေါင်းစည်းမှု (အခန်းကဏ္ဍ: tmux၊ ဗားရှင်း: 1)
Tmux ရင်းမြစ် commit မမှန်ပါ။Tmux ပစ်မှတ် ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်က ရွေးထားသော ပလက်ဖောင်း အချက်အလက်နှင့် မကိုက်ညီပါ။tmux ပစ်မှတ် မန်နီဖက်စ်ဖိုင်Tmux ပစ်မှတ် မန်နီဖက်စ်ဖိုင်တွင် ရွေးထားသည့် ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင်များ ထပ်နေသည်။Tmux ပစ်မှတ် မန်နီဖက်စ်ဖိုင်၏ digest က လက်မှတ်ထိုးထားသည့် စစ်ဆေးပေါင်းလဒ်များနှင့် မကိုက်ညီပါ။Tmux ပစ်မှတ် မန်နီဖက်စ်ဖိုင် မမှန်ပါ (1)။Tmux ပစ်မှတ် မန်နီဖက်စ်ဖိုင်တွင် 1 မပါပါ။Tmux ပစ်မှတ် မန်နီဖက်စ်ဖိုင်တွင် ရွေးထားသော ဘီလ်ဒ်မှ ထွက်လာသည့် ဖိုင် မပါပါ။Tmux ပစ်မှတ် 1 ကို မပံ့ပိုးပါ။ဤကွန်ပျူတာတွင် solstone အက်ပ်ကို ထည့်ရန် သုံးရန် —ကနဦး စီစဉ်သတ်မှတ်မှုကို အပြီးသတ်ရန် ဂျာနယ်လိပ်စာ အဆုံးတွင် 1 ထည့်ပြီး ဖွင့်ပါ။ ပုံမှန်အားဖြင့် 2 ဖြစ်သည်။စနစ်၏ အပ်ဒိတ်ကိရိယာမှတစ်ဆင့် အပ်ဒိတ်များရရန် solstone သိုမှီးရာကို ထည့်ပါ — 1ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း ဖိုင်လမ်းညွှန် 1 တွင် ရေးမရပါ။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းတွင် စိတ်မချရသည့် လည်ပတ်နိုင်သောဖိုင် လမ်းကြောင်း ပါသည်။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းတွင် စိတ်မချရသည့် ပစ်မှတ် ပါသည်။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းက ထည့်သွင်းထားမှု အခြေအနေနှင့် မကိုက်ညီပါ။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းတွင် ဝန်ဆောင်မှု မူဝါဒ မမှန်ပါ။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း မပြည့်စုံပါ။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းတွင် ဝန်ဆောင်မှု မူဝါဒ မပါပါ။1 အတွက် ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်းက ၎င်းပိုင် လမ်းကြောင်းများ၏ အပြင်ဘက်ကို ညွှန်းသည်။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း လမ်းကြောင်းက ဖတ်နိုင်သော သာမန်ဖိုင် မဟုတ်ပါ။ဖိုင်အဆင့်ဆင့် ထည့်သွင်းမှုမှတ်တမ်း လမ်းကြောင်း 1 က သာမန်ဖိုင် မဟုတ်ပါ။မထည့်သွင်းမီ 1 အတွက် ဖိုင်အဆင့်ဆင့် အခြေအနေ ပြောင်းသွားသည်။1 အတွက် ဖိုင်အဆင့်ဆင့် အခြေအနေတွင် ပိုင်ဆိုင်မှုမှတ်တမ်း မရှိပါ။1 အတွက် ဖိုင်အဆင့်ဆင့် အခြေအနေ မပြည့်စုံပါ။စီစဉ်မသတ်မှတ်ရသေးသော ပက်ကေ့ချ် 1 က စောင့်ဆိုင်းနေသည့် ထည့်သွင်းမှုနှင့် မကိုက်ညီပါ။စီစဉ်မသတ်မှတ်ရသေးသော ပက်ကေ့ချ် 1 အတွက် ကိုက်ညီသော စောင့်ဆိုင်းနေသည့် ထည့်သွင်းမှု မရှိပါ။ 2 ကို စစ်ဆေးပါ။ဖြုတ်မှု ပြီးဆုံးပါပြီ။1 အတွက် ဖြုတ်မှု ကိုင်တွယ်သည့် အစိတ်အပိုင်း အလုပ်မလုပ်ပါ။1 အတွက် ဖြုတ်မှု ကိုင်တွယ်သည့် အစိတ်အပိုင်း မရှိပါ။အသိအမှတ်မပြုသည့် ကွန်မန်း ထည့်တန်ဖိုး — 1မသိသော လမ်းကြောင်း — 1မသိသော အစိတ်အပိုင်း — 1မသိသော mac အစိတ်အပိုင်း — 1Desktop အတွက် မပံ့ပိုးသော ဗိသုကာပုံစံ — 1Tmux အတွက် မပံ့ပိုးသော ဗိသုကာပုံစံ — 1မပံ့ပိုးသော 1 — 2မပံ့ပိုးသော URL လိပ်စာစနစ် — 1အဆင့်မြှင့်မှု ပြီးဆုံးပါပြီ။URL တွင် ခွင့်မပြုသော fragment ပါသည် — 1URL တွင် ခွင့်မပြုသော userinfo ပါသည် — 1ဤရှဲလ်တွင် အက်ပ်များကို သုံးရန်: 1မန်နီဖက်စ်ဖိုင်တွင် 3 ပေါ်ရှိ 2 အတွက် မျိုးကွဲ 1 မပါပါ။Journal ထည့်သွင်းမှုကို မဖယ်ရှားမီ စစ်ဆေးအတည်ပြုပါ။မတွေ့ပါကို မတွေ့ပါ1 ကို ထားရမည့်နေရာသို့ မရွှေ့ခဲ့ပါ။ဤထည့်သွင်းရေးပရိုဂရမ်၏ မှတ်တမ်း မရှိသဖြင့် ၎င်းက မပြောင်းပါ။ ဘာကိုမျှ မပြောင်းထားပါ။ဂျာနယ်နှင့် solstone အက်ပ်က အလိုအလျောက် အပ်ဒိတ်လုပ်သည်။ တစ်ရက်တစ်ကြိမ် ဗားရှင်းအသစ် ရှိမရှိ စစ်ဆေးပြီး နောက်ခံတွင် ထည့်သွင်းသည်။ ဂျာနယ်က အလိုအလျောက် ပြန်မစတင်ပါ။ နောက်တစ်ကြိမ် စတင်ချိန်တွင် ဗားရှင်းအသစ်ကို သုံးမည်။ ပိတ်ရန် — 1ယခု ဂျာနယ်ကို ရှိနေသည့်နေရာ 1 ၌ပင် ဤထည့်သွင်းရေးပရိုဂရမ်ဖြင့် အပ်ဒိတ်လုပ်သည်။ဂျာနယ်က အလိုအလျောက် အပ်ဒိတ်လုပ်သည်။ တစ်ရက်တစ်ကြိမ် ဗားရှင်းအသစ် ရှိမရှိ စစ်ဆေးပြီး နောက်ခံတွင် ထည့်သွင်းသည်။ ဂျာနယ် နောက်တစ်ကြိမ် စတင်ချိန်တွင် ဗားရှင်းအသစ်ကို သုံးမည်။ ပိတ်ရန် — 11။ ဂျာနယ်ကို ရှိနေသည့်နေရာ 2 ၌ပင် အပ်ဒိတ်လုပ်ခဲ့သော်လည်း ဤထည့်သွင်းရေးပရိုဂရမ်က လွှဲယူခဲ့ခြင်း မရှိပါ။ အထက်ပါ ပြဿနာကို ပြင်ပြီးလျှင် တူညီသည့် 3 ကွန်မန်းကို ထပ်သုံးပါ။သုံးနေသည့် ပက်ကေ့ချ် စီမံကိရိယာ
SOLSTONE_PACK_my
}
_sol_load_zh_Hans() {
    _sol_pack_load <<'SOLSTONE_PACK_zh_Hans'
  1) 全部可用（journal、桌面）
  1) 全部可用（journal、桌面、tmux）
  1) journal 应用和 solstone 应用
  2) 仅 journal 应用
  2) 仅 journal
  3) 仅桌面
  3) 仅 solstone 应用
  3) 仅 solstone 应用（包含终端，有无桌面均可）
  4) 仅 tmux
运行安装程序需要有主目录已经安装了 journal 1 如需帮助，参见 2已经从 1 或 2 软件包安装了 journal 3 要用这个安装程序移除它，先带 4 运行这个安装程序以记录它，然后再移除。已经从 1 或 2 软件包安装了 journal 3 要用这个安装程序更新它，改用 4 运行。在 1 已经安装了 journal 2在 1 已经安装了 journal 2 要完成或更新该 journal，运行：3这台电脑上也安装了一个 journal 软件包设置完成后，打开 12，并选择配对设备来生成它的配对链接。设置完成后，运行 1 2，并选择配对设备来生成它的配对链接。设置完成后，在这台电脑上运行 1 2，一分钟内在另一台电脑上打开该链接，并选择配对设备来生成它的配对链接。所选组件都已成功安装在 1 留下了一份空的软件包回执
已有的 journal 安装使用的是底层 journal 初始准备；用 1 2 更新它1 2；3。没有做任何更改。修复方法：4，然后再次运行安装程序。另一个平台安装正持有 1 处的目录树锁安装期间出现了 1；没有替换任何内容solstone 平台不支持架构 1可用的 mac 组件：journal 应用、solstone 应用初始准备接口约定版本 1 不受支持（需要 >= 2）初始准备修订号 1 不受支持（需要 >= 2）1 不能与 2 或 3 组合使用1 不能包含控制字符不能同时安装 journal 和 cli（来源不明确）使用 1 2、3、4、5 或 6 选择要安装的内容。例如：7使用 1 2、3、4 或 5 选择要安装的内容。例如：6选择 1 或 2组件 1 被目录树路线和软件包路线同时认领组件 1 尚未安装；升级不会安装任何新内容组件 1 由软件包持有组件 1 由目录树持有1 包含不支持的 shell 或路径语法无法以原子方式发布 1 的当前指针无法以原子方式发布 1 的公开入口链接无法以原子方式发布目录树安装回执无法在 1 中创建受保护的暂存目录无法创建组件目标位置 1无法创建公开二进制文件目录 1无法创建安装程序工作区无法创建目录树回执目录 1无法分离已验证的 1 磁盘映像无法丢弃空的目录树卸载回执无法下载并验证 1。检查你的连接或 2，然后重试。无法从 1 下载；检查上方的错误信息后重试无法将 1 解压到它的内容寻址目标位置无法解压已验证的 1 归档文件。无法在 2 中安装 1在接管 journal 之前，无法保留一份安装回执副本。没有做任何更改。无法将 1 设为可执行无法将 1 安装处理程序设为可执行无法将 1 卸载处理程序设为可执行无法挂载已下载的 1 磁盘映像无法为 1 准备挂载点无法准备安装程序运行时无法保留软件包回执区段无法为 1 保留软件包回执区段无法为 1 保留软件包回执区段无法保留 1 回执区段无法保留未更改的 1 回执区段无法保护安装程序工作区无法发布软件包回执无法发布软件包卸载回执无法发布刷新后的软件包回执无法发布软件包回执标头无法发布目录树回执标头无法发布目录树卸载回执无法查询软件包 1无法查询 1 的软件包标识无法读取 1无法读取 1 的软件包标识无法读取软件包回执无法读取 1 软件包所安装的文件。无法记录缺失的指针 1无法记录现有路径 1无法记录现有指针 1无法记录 1 的状态无法记录待处理的 journal 安装无法移除已完成的目录树回执1；无法移除位于 2 的不完整载荷无法移除 journal 归属指针无法移除 journal 载荷版本无法移除软件包 1；检查上方的输出无法移除 1 的当前指针无法从你的 shell 启动文件中移除 journal 的 1 行无法移除 1 载荷无法移除 1 的公开入口链接无法保留软件包回执状态无法保留软件包回执状态无法为 1 暂存当前指针无法暂存处理程序回滚状态无法在 2 中暂存 1无法暂存安装程序运行时无法暂存软件包组件回执无法暂存软件包回执无法创建用于读取软件包回执的暂存文件无法暂存指针回滚状态无法为 1 暂存公开入口链接无法暂存刷新后的软件包回执无法为 1 暂存服务回滚无法暂存服务回滚状态无法暂存软件包回执标头无法暂存待处理的 journal 回执无法暂存 1 回执区段无法暂存目录树安装回执无法暂存目录树回执标头无法暂存目录树卸载回执无法对照已签名的发布版本验证已安装的 1 文件。安装较新的发布版本。无法写入安装程序运行时1 的密码学校验失败安装 mac 应用需要 11 的当前路径已存在，但不是由平台管理的符号链接1 的当前指针与其回执不符Desktop 产物摘要无效Desktop 产物成员缺少 1Desktop 产物数组无效Desktop 的 Cargo.lock 摘要无效Desktop 原生产物与所选平台条目不符Desktop 原生标识与所选平台条目不符desktop 原生清单Desktop 原生清单包含重复的所选产物Desktop 原生清单无效（1）Desktop 原生清单缺少 1Desktop 原生清单缺少所选产物Desktop 原生清单 1 不受支持desktop 原生签名Desktop 所选文件名与其产物生成途径不符Desktop 所选路线无效  - desktop: solstone Desktop（角色：desktop，版本：1）
Desktop 源提交无效1 磁盘映像solstone 只会向前更新（1 早于 2）。未做任何更改。如果你传入了 3，去掉它再运行一次安装程序即可安装最新版本。下载1 下载失败；检查上方的错误信息后重试正在下载 1比较 Debian 软件包版本需要 1需要 1 才能检测软件包的归属1 的可执行文件与其回执不符1 的可执行文件没有归属在解压后的目录树中找不到可执行文件 1预期在 1 有一个应用包下载 1 失败设置 journal 时需要指定用于测试的软件包根目录2 软件包中的 1 与已签名的发布版本不匹配。完成设置：1 2完成设置：12在刚打开的浏览器里完成设置。如果把它关了，运行：1 2从另一台电脑，通过 1 转发 journal 的端口：2 软件包中的 1 缺失，或不是普通文件。无法安装软件包 1；检查上方的输出1 协议仅允许用于回环主机：21 状态 2，来自 3下载 3 时出现 1 状态 21 主机未获批准：2在发布当前指针之前注入了失败注入的目录树卸载中断安装完成。安装目录：11 的安装处理程序失败缺少 1 的安装处理程序1 的安装回执角色不正确1 的安装回执格式错误安装回执对 1 有重复的归属安装回执不是可读的普通文件安装已中断；没有替换现有应用安装已中断；重试前保留已安装的文件和回执安装已中断已安装的文件存在，但没有归属回执已安装的 journal 软件包归角色 1 所有已安装的软件包 1 没有唯一的软件包回执已安装的软件包 1 与预期回执不符已安装的软件包 1 与载荷回执不符已安装的软件包 1 的回执阶段无效已安装的软件包 1 没有归属回执已安装的软件包 1 有意外的架构 2已安装的软件包标识与候选 1 不符已安装的软件包 1 版本 2 比候选 3 新1 的已安装状态没有平台回执；保留已安装的文件；无法确立平台归属无法为此次更新确认已安装的 1 更新验证程序组件选择无效：“1”组件选择无效：“1”（要跳过菜单，运行：2；可选项：3）安装程序来源无效：1回环来源无效：1平台版本无效：1发布通道无效：11 已经安装；更新在应用内进行。1 不是可用的应用程序目录'1' 不是可选项之一。
1 不可写；下载该应用，并用 2 把它移到那里需要它，这样两次安装才不会同时进行需要它来检查每一次下载需要它来解压每一次下载它不是从 1 安装的它的当前指针无法读取当前指针指向所属目录树之外它的安装回执没有记录签名验证它的安装回执使用了不受支持的模式安装回执中的 1 必须有且仅有一项它的安装回执不是可读文件它的安装回执不是用于目录树安装的它的安装回执过大它的安装回执记录的版本无效它的安装回执记录了不受支持的角色或设置状态它的安装回执没有记录发布通道它的 journal 命令报告的并不是安装回执中的版本它的 journal 命令缺失它的版本目录或当前指针缺失journal 校验和附属文件journal 校验和附属文件与所选平台条目不符journal 校验和附属文件无效（1）journal 校验和附属文件缺少必需文件 1未能彻底卸载 journaljournal 命令与它所属的目录树不符journal 当前指针没有归属journal 当前指针无法读取journal 的当前指针指向所属目录树之外journal 的当前目标缺失journal 安装回执与已安装状态不符journal 安装未完成；查看上方的输出journal 启动器与已安装状态不符journal 启动器版本与其回执不符journal 最低初始准备修订号无效journal 原生文件映射与所选平台条目不符journal 原生标识与所选平台条目不符journal 原生清单journal 原生清单无效（1）journal 原生清单缺少 1journal 原生清单缺少必需文件 1journal 原生签名journal 载荷包含不支持的符号链接journal 发布提交无效journal 发布字段 1 与所选平台条目不符journal 的发布标识与所选平台条目不符journal 发布清单的锁定摘要无效journal 发布元数据journal 发布元数据无效（1）journal 所选文件名与其产物生成途径不符journal 所选路线无效journal 设置未完成；查看上方的输出。问题解决后，再次运行同一个 1 命令。如果模型安装未完成，先运行 2 3。  - journal: solstone journal（角色：journal/cli，版本：1）
你的 journal 会在浏览器中打开。要为它自己的窗口安装桌面库，运行 1。你的 journal 会在浏览器中打开。要在这台电脑上使用 journal 窗口，安装带 AppArmor 配置文件的 solstone 桌面系统软件包。最新平台版本无效最新版本响应格式错误macOS 未接受下载的 1macOS 未接受下载的 1 磁盘映像macOS 未接受已安装的 1无法确定 macOS 版本不支持 macOS 版本 1清单目录坐标与所请求的坐标不一致清单 1 超出最大位数清单 1 无效清单包含重复的键（1）清单缺少必填字段 1清单通道与所请求的通道不一致清单通道无效清单的最低安装程序修订号无效清单的平台密钥 ID 与内置的固定密钥 ID 不一致清单的平台密钥 ID 无效清单平台版本与所请求的坐标不一致清单平台版本无效清单协议版本必须为 1清单被 RFC 8785 schema 白名单解析器拒绝（1）清单要求最低安装程序修订号为 1（当前安装程序的修订号为 2）校验期间 1 变得不可用。重新运行安装程序。把 solstone for tmux 移入 solstone 应用？回答 1 或 2: 来自 2 的多跳重定向或非 200 状态码（1）原生验证方 1“2”与组件 desktop 的预期固定值“3:4”不一致原生验证方 1“2”与组件 4 的预期固定值“3”不一致1 需要一个值1 需要一个值；参见 21 需要绝对目录1 2 需要 3，但未找到。未做任何更改。要修复：省去 4，安装程序会使用默认的目录树路线。这两个接下来：从应用菜单打开 solstone。它的 journal 标签页会找到这台电脑上的 journal，或从另一台电脑上的 journal 接收配对链接。没有选择任何组件没有选择任何组件（要跳过菜单，运行：1；可选项：2）未检测到可供升级的已安装组件1工具 2 和 31。你的 journal 中没有任何内容被移除。2 同一条 3 命令，即可完成 journal 的安装。注意：1注意：1 已安装，但其磁盘映像仍挂载着。在这台电脑上，solstone 应用不会收下你的屏幕、音频或桌面活动，除非你在应用里把它们打开。上面的问题解决后，运行上面的问题解决后，运行下载 solstone 需要其中之一操作系统 1 不受 solstone 支持或者从应用菜单打开 solstone：它的 journal 标签页会找到你的 journal，按一次即可连接。源未获批准：1软件包命令在运行前需要批准软件包命令计划不可用软件包命令未获批准软件包数据库未确认 1 的载荷回执软件包数据库中 1 的身份与其回执不一致软件包辅助程序未能规划软件包 1软件包辅助程序 PING 失败在 1 找不到软件包辅助程序脚本1 的软件包身份格式错误软件包操作需要 1 权限；运行 2 后重试，或改用目录树路线软件包操作需要 1；安装它，或改用目录树路线软件包拥有的 journal 启动器不可用软件包拥有的启动器 1 不可用软件包查询返回了不受支持的状态软件包查询返回了格式错误的缺失结果软件包查询返回了格式错误的身份软件包查询返回了格式错误的输出1 的软件包回执与这台主机的软件包途径不一致1 的软件包回执格式错误1 的软件包回执未得到软件包数据库确认软件包回执不是可读的普通文件软件包 1 仍处于已安装状态软件包路线需要 1；安装它，或改用目录树路线1 的软件包状态没有归属回执1 的软件包状态需要用 2 检查1 的载荷目录没有归属平台目录平台签名预览完成；未做任何更改。预览完成；未做任何更改生产安装程序的源必须为 1公共路径 1 已存在，但不是平台管理的符号链接1 的公开入口链接与其回执不一致1；恢复未完成；保留载荷和回执以供检查来自 1 的重定向响应缺少 Location 头禁止重定向更改 scheme 或 authority把 1 和 2 换成这台电脑的 3 登录名和地址，并保持该终端打开。第二个端口让这台电脑上的智能体从你另一台电脑的浏览器完成连接。把 1 和 2 换成这台电脑的 3 登录名和地址。保持该终端打开，然后在另一台电脑上打开 45。第二个端口让这台电脑上的智能体从该浏览器完成连接。1 响应超过 2 字节需要 1 才能检测软件包的归属运行运行以将要使用 solstone 的人的身份运行安装程序，或传入 1，并以那个人的身份设置服务再次运行同一条 1 命令。运行此软件包命令？回答 1 或 2schema 1 清单不得包含 1schema 2 清单缺少 1schema 2 清单版本必须等于 components.journal.version选择 1-3，或按 1 以仅选 journal 应用：按编号选择组件（1-3），或按 1 仅选择 journal：按编号选择组件（1-4），或按 1 仅选择 journal：所选二进制文件无法用于移除 1 服务所选组件已成功卸载所选 mac 应用已成功安装。打开它们以完成设置并接收更新。1 服务操作失败；查看上方的诊断信息未能移除 1 的服务已跳过服务的设置与启动（1）。2 的 1 不一致（预期为 3，实际为 4）
solstone 的 linux 版：

solstone 的 mac 版：
无法将 solstone for tmux 移入 solstone 应用；已将其保留在原位solstone for tmux 尚未移动；稍后再次运行升级已保留 solstone for tmux；未批准移动已将 solstone for tmux 移入 solstone 应用，但无法移除旧安装未能移动 solstone for tmux：它需要的一项设置无法保存solstone for tmux 未移入 solstone 应用。要移动它，以你自己的身份运行此安装程序，不要以 root 身份运行。solstone for tmux 未移入 solstone 应用：这台电脑目前还不能这样移动。solstone for tmux 未移入 solstone 应用：无法创建 12macOS 上的 solstone 需要 Apple Siliconsolstone 平台目录：
solstone 需要 macOS 15 或更高版本1 身份验证失败终端是 solstone 应用的一部分；选择 desktop 组件测试注入导致软件包全局刷新失败该选项只适用于 linux 安装浏览器打不开。打开上方的设置链接。浏览器打不开。运行上方的命令。桌面应用不适用于 1下载的 1 代码签名无效下载的 1 应用包标识符不正确下载的 1 签名团队不正确无法读取下载的 1 的签名身份下载的 1 磁盘映像签名无效1 软件包所安装的文件不是已签名发布中的文件。已安装的 1 代码签名无效已安装的 1 应用包标识符不正确已安装的 1 签名团队不正确无法读取已安装的 1 的签名身份无法识别 1 中的 journal，因此此安装程序没有接管它：2。未做任何更改。如需帮助，参见 31 中的 journal 走的是 2 通道。要让它留在该通道，加上 3 4 后重新运行同一命令。未做任何更改。1 中的 journal 是以 2 安装的。要更新它，加上 3 4 后重新运行同一命令。未做任何更改。1 中的 journal 是由 journal 自己的安装程序安装的。要用此安装程序移除它，先加上 2 运行此安装程序，以便就地接管该 journal，然后再移除。未做任何更改。1；journal 已安装并可以使用，但此安装程序未能记下这件事。上面的问题解决后，重新运行同一条 2 命令来记下它。journal 安装程序未校验现有文件。journal 已安装，但其模型安装没有完成。你的 journal 中没有任何内容被移除。要完成它，运行：1 2，然后 31。journal 未安装，因此 2 同一条 3 命令。mac 应用安装程序不会移除应用mac 应用安装程序使用当前的发布通道mac 应用会自行更新；打开每个应用即可更新它mac 下载的重定向格式错误mac 的下载被重定向到了获准的发布通道之外软件包数据库为 1 软件包列出的不是文件：2。12 软件包与已签名发布不一致。这台电脑上的 1 软件包适用于 2，而此发布适用于 3。这台电脑上的 1 软件包，即 2，比此发布更新。这台电脑上的 1 软件包尚未完整安装。先用 2 检查。这台电脑上的 1 软件包现在由此安装程序更新。solstone 应用目前还不能在这台电脑上启动，因为它需要的库尚未安装1。用 2 安装这些库，然后重新运行同一命令。solstone 应用无法接管 solstone for tmux：1solstone 应用无法接管 solstone for tmux（退出码 1）它选中的版本与其安装回执不一致它选中的版本与其发布记录不一致它选中的版本含有无效的摘要记录它选中的版本没有 1 记录它选中的版本不是真实目录然后从应用菜单打开 solstone：它的 journal 标签页会找到你的 journal，按一次即可连接。然后在这台电脑上运行 1 2，它会输出一个链接。一分钟内在另一台电脑上打开该链接。这台电脑在 1 还有第二套 journal 安装，来自 journal 自己的安装程序，因此此安装程序不会改动其中任何一个。未做任何更改。如需帮助，参见 21；此安装程序无法将安装回执放回 21 此安装程序没有接管它。未做任何更改。1。此安装程序没有接管你的 journal，它仍像以前一样在 2 里工作。3 同一条 4 命令再试一次。这会安装 solstone 应用，把 solstone for tmux 移入它，并移除 solstone for tmux。仍在等待处理的内容会通过 solstone 应用进入你的 journal，无法进入的部分留在这台电脑上。这会把 solstone for tmux 移入 solstone 应用，并移除 solstone for tmux。仍在等待处理的内容会通过 solstone 应用进入你的 journal，无法进入的部分留在这台电脑上。如果 solstone 应用还没有配对，它会与 solstone for tmux 使用的 journal 配对。此发布无法校验已安装的 journal 程序。要校验当前安装，使用来自 1 的 journal 安装程序，并带上其安装回执中的已安装前缀、角色和 journal 版本。此发布没有 1 软件包的文件清单。此发布中 1 软件包的文件清单不可用。Tmux 产物摘要无效Tmux 产物成员缺少 1Tmux 的 artifacts 数组无效tmux 校验和清单Tmux 校验和清单无效（1）Tmux 校验和清单缺少 1tmux 校验和签名Tmux 可执行文件摘要无效Tmux 可执行文件身份与所选平台条目不一致Tmux 原生身份与所选平台条目不一致Tmux 所选产物的摘要与已签名校验和不一致Tmux 所选文件名与其产物生成途径不符Tmux 所选路线无效  - tmux: solstone Tmux 集成（角色：tmux，版本：1）
Tmux 源代码提交无效Tmux 目标产物与所选平台条目不一致tmux 目标清单Tmux 目标清单包含重复的所选产物Tmux 目标清单摘要与已签名校验和不一致Tmux 目标清单无效（1）Tmux 目标清单缺少 1Tmux 目标清单缺少所选产物不支持 Tmux 目标 1要在这台电脑上添加 solstone 应用，运行：要完成设置，打开你的 journal 地址，并在末尾加上 1，通常是 2。要通过系统的更新程序获取更新，添加 solstone 仓库：1目录树回执所在目录 1 不可写1 的目录树回执包含不安全的可执行文件路径1 的目录树回执包含不安全的目标1 的目录树回执与已安装状态不一致1 的目录树回执含有无效的服务策略1 的目录树回执不完整1 的目录树回执缺少服务策略1 的目录树回执引用了不属于该安装的路径目录树回执路径不是可读的普通文件目录树回执路径 1 不是普通文件1 的目录树状态在安装前已改变1 的目录树状态没有归属回执1 的目录树状态不完整未配置的软件包 1 与待完成的安装不一致未配置的软件包 1 没有匹配的待完成安装；检查 2卸载完成。1 的卸载处理程序失败缺少 1 的卸载处理程序未知参数：1未知路线：1无法识别的组件：1无法识别的 mac 组件：1桌面不支持此架构：1Tmux 不支持此架构：1不支持的 1：2不支持的 URL scheme：1升级完成。URL 含有禁止的片段：1URL 含有禁止的 userinfo：1要在此 shell 中使用这些应用：1清单中缺少 3 上 2 的变体 1移除前先校验 journal 的安装。都没有找到未找到1 未移到应在的位置没有此安装程序的记录，因此此安装程序不会改动它。未做任何更改。你的 journal 和 solstone 应用会自行更新：每天一次，检查新版本并在后台安装。你的 journal 不会自行重启；新版本会在它下次启动时开始运行。要关闭此功能：1你的 journal 现在由此安装程序从其现有位置更新：1你的 journal 会自行更新：每天一次，检查新版本并在后台安装。新版本会在你的 journal 下次启动时开始运行。要关闭此功能：11。你的 journal 已在原处更新，位于 2，但此安装程序没有接管它。上面的问题解决后，重新运行同一条 3 命令。你的软件包管理器
SOLSTONE_PACK_zh_Hans
}
_sol_load_fr() {
    _sol_pack_load <<'SOLSTONE_PACK_fr'
  1) tout ce qui est disponible (journal, app de bureau)
  1) tout ce qui est disponible (journal, app de bureau, tmux)
  1) l’app journal et l’app solstone
  2) l’app journal uniquement
  2) journal uniquement
  3) app de bureau uniquement
  3) l’app solstone uniquement
  3) l’app solstone uniquement (inclut le terminal, avec ou sans bureau)
  4) tmux uniquement
un répertoire personnel est nécessaire pour lancer le programme d’installationUn journal est déjà installé 1 Pour obtenir de l’aide, consulte 2Un journal est déjà installé depuis un paquet 1 ou 2 3 Pour le supprimer avec cet installateur, lance d’abord l’installateur avec 4 pour consigner le journal, puis supprime-le.Un journal est déjà installé depuis un paquet 1 ou 2 3 Pour le mettre à jour avec cet installateur, lance-le plutôt avec 4.Un journal est déjà installé dans 1 2Un journal est déjà installé dans 1 2 Pour terminer l’installation ou mettre à jour ce journal, exécute : 3un paquet du journal est aussi installé sur cet ordinateuraprès la configuration, ouvre 12 et choisis "associer un appareil" pour créer le lien d’association.après la configuration, exécute 1 2 et choisis "associer un appareil" pour créer le lien d’association.après la configuration, exécute 1 2 sur cet ordinateur, ouvre le lien sur l’autre ordinateur dans la minute, puis choisis "associer un appareil" pour créer le lien d’association.Tous les composants sélectionnés ont été installésun reçu de paquet vide a été laissé dans 1
un journal installé utilise l’amorçage de bas niveau. mets-le à jour avec 1 21 2, et 3. Rien n’a changé. Pour corriger le problème : 4, puis relance l’installateur.Une autre installation de la plateforme détient le verrou de l’arborescence dans 11 est apparu pendant l’installation. rien n’a été remplacé.L’architecture 1 n’est pas prise en charge par la plateforme solstoneComposants disponibles sur mac : app journal, app solstoneLa version 1 du contrat d’amorçage n’est pas prise en charge (>= 2 requis)La révision 1 de l’amorçage n’est pas prise en charge (>= 2 requis)1 ne peut pas être combiné avec 2 ou 31 ne peut pas contenir de caractères de contrôleImpossible d’installer journal et cli en même temps (source ambiguë)choisis quoi installer avec 1 2, 3, 4, 5 ou 6. par exemple : 7choisis quoi installer avec 1 2, 3, 4 ou 5. par exemple : 6choisis 1 ou 2Le composant 1 est revendiqué à la fois par l’arborescence et par le paquetLe composant 1 est absent. La mise à niveau n’installe aucun nouveau composant.Le composant 1 est géré par le paquetLe composant 1 est géré par l’arborescence1 contient une syntaxe shell ou de chemin non prise en chargeImpossible de publier de façon atomique le pointeur courant de 1Impossible de publier de façon atomique le pointeur public de 1Impossible de publier de façon atomique le reçu d’installation dans l’arborescenceImpossible de créer un répertoire de préparation protégé dans 1Impossible de créer la destination du composant 1Impossible de créer le répertoire public des binaires 1Impossible de créer l’espace de travail de l’installateurImpossible de créer le répertoire des reçus de l’arborescence 1Impossible de détacher l’image disque vérifiée de 1Impossible de supprimer le reçu vide de désinstallation de l’arborescenceImpossible de télécharger et de vérifier 1. Vérifie ta connexion ou 2, puis réessaie.impossible de télécharger depuis 1 ; vérifie toute erreur ci-dessus et réessaieImpossible d’extraire 1 vers sa destination adressée par contenuImpossible d’extraire l’archive 1 vérifiée.Impossible d’installer 1 dans 2Impossible de conserver une copie du reçu d’installation avant de reprendre la gestion du journal. Rien n’a changé.Impossible de rendre 1 exécutableImpossible de rendre exécutable le gestionnaire d’installation de 1Impossible de rendre exécutable le gestionnaire de désinstallation de 1Impossible de monter l’image disque téléchargée de 1Impossible de préparer un point de montage pour 1impossible de préparer l’environnement d’exécution de l’installateurImpossible de conserver la section du reçu de paquetimpossible de conserver la section du reçu de paquet pour 1Impossible de conserver la section du reçu de paquet pour 1Impossible de conserver la section 1 du reçuImpossible de conserver la section inchangée 1 du reçuImpossible de protéger l’espace de travail de l’installateurImpossible de publier le reçu de paquetImpossible de publier le reçu de désinstallation du paquetimpossible de publier le reçu de paquet actualiséImpossible de publier l’en-tête du reçu de paquetImpossible de publier l’en-tête du reçu de l’arborescenceImpossible de publier le reçu de désinstallation de l’arborescenceImpossible d’interroger le paquet 1Impossible d’obtenir l’identité du paquet pour 1Impossible de lire 1Impossible de lire l’identité du paquet pour 1Impossible de lire le reçu de paquetImpossible de lire les fichiers installés par le paquet 1.Impossible de consigner l’absence du pointeur 1Impossible de consigner le chemin existant 1Impossible de consigner le pointeur existant 1impossible de consigner l’état du chemin 1Impossible de consigner l’installation en attente du journalImpossible de supprimer le reçu de l’arborescence terminé1 ; impossible de supprimer la charge utile incomplète dans 2Impossible de supprimer les pointeurs de gestion du journalImpossible de supprimer les versions de la charge utile du journalimpossible de supprimer le paquet 1 ; vérifie toute sortie ci-dessusImpossible de supprimer le pointeur courant de 1Impossible de retirer les lignes 1 du journal de tes fichiers de démarrage du shellImpossible de supprimer la charge utile de 1Impossible de supprimer le pointeur public de 1Impossible de conserver l’état du reçu de paquetimpossible de conserver l’état du reçu de paquetImpossible de préparer le pointeur courant de 1impossible de préparer l’état de restauration du gestionnaireImpossible de préparer 1 dans 2impossible de préparer l’environnement d’exécution de l’installateurImpossible de préparer le reçu de composant du paquetImpossible de préparer le reçu de paquetImpossible de préparer la lecture du reçu de paquetImpossible de préparer l’état de restauration du pointeurImpossible de préparer le pointeur public de 1impossible de préparer le reçu de paquet actualiséimpossible de préparer la restauration du service pour 1impossible de préparer l’état de restauration du serviceImpossible de préparer l’en-tête du reçu de paquetImpossible de préparer le reçu du journal en attenteImpossible de préparer la section 1 du reçuImpossible de préparer le reçu d’installation dans l’arborescenceImpossible de préparer l’en-tête du reçu de l’arborescenceImpossible de préparer le reçu de désinstallation de l’arborescenceImpossible de vérifier les fichiers 1 installés par rapport à la version signée. Installe une version plus récente.impossible d’écrire l’environnement d’exécution de l’installateurÉchec de la vérification cryptographique de 11 est nécessaire pour installer les apps macLe chemin courant pour 1 existe, mais la plateforme ne le gère pas comme lien symboliqueLe pointeur courant pour 1 ne correspond pas à son reçuL’empreinte de l’artefact de bureau est invalideIl manque 1 dans l’artefact de bureauLe tableau des artefacts de bureau est invalideL’empreinte du Cargo.lock de l’app de bureau est invalideL’artefact natif de bureau ne correspond pas à l’entrée de plateforme sélectionnéeL’identité native de l’app de bureau ne correspond pas à l’entrée de plateforme sélectionnéemanifeste natif de l’app de bureauLe manifeste natif de l’app de bureau comporte des doublons parmi les artefacts sélectionnésLe manifeste natif de l’app de bureau est invalide (1)Il manque dans le manifeste natif de l’app de bureau : 1L’artefact sélectionné manque dans le manifeste natif de l’app de bureauLe manifeste natif de l’app de bureau n’est pas pris en charge : 1signature native de l’app de bureauLe nom de fichier sélectionné pour l’app de bureau ne correspond pas à la route pour laquelle il a été produitLa route sélectionnée pour l’app de bureau est invalide  - desktop : app solstone de bureau (rôle : desktop, version : 1)
Le commit source de l’app de bureau est invalideimage disque de 1solstone ne se met à jour que vers une version plus récente (1 est antérieure à 2). rien n’a été modifié. si tu as indiqué 3, relance l’installateur sans cette option pour installer la dernière version.téléchargementéchec du téléchargement de 1 ; vérifie toute erreur ci-dessus et réessaietéléchargement de 1 en cours1 est nécessaire pour comparer les versions des paquets Debian1 est nécessaire pour déterminer quel paquet gère l’installationL’exécutable de 1 ne correspond pas à son reçuLa gestion de l’exécutable de 1 n’est pas attribuéeL’exécutable 1 est introuvable dans l’arborescence extraiteUn paquet d’application était attendu à l’emplacement 1Échec du téléchargement de 1Une racine de paquet factice est nécessaire pour configurer le journal1 du paquet 2 ne correspond pas à la version signée.termine la configuration : 1 2termine la configuration : 12termine la configuration dans le navigateur qui vient de s’ouvrir. si tu le fermes, exécute : 1 2depuis un autre ordinateur, redirige les ports du journal via 1 :Il manque 1 du paquet 2, ou ce n’est pas un fichier ordinaire.impossible d’installer le paquet 1 ; vérifie toute sortie ci-dessusLe schéma 1 n’est autorisé que pour les hôtes de bouclage : 2État 1 2 renvoyé par 3État 1 2 lors du téléchargement de 3Hôte 1 non approuvé : 2Échec injecté avant la publication du pointeur courantInterruption injectée de la désinstallation de l’arborescenceinstallation terminée.répertoire d’installation : 1Le gestionnaire d’installation a échoué pour 1Il manque le gestionnaire d’installation pour 1Le reçu d’installation de 1 indique le mauvais rôleLe reçu d’installation de 1 est mal forméLe reçu d’installation comporte plusieurs attributions de gestion pour 1Le reçu d’installation n’est pas un fichier ordinaire lisibleinstallation interrompue. aucune app existante n’a été remplacée.installation interrompue. conserve les fichiers installés et les reçus avant de réessayer.l’installation a été interrompueDes fichiers installés existent sans reçu de gestionLe paquet du journal installé est géré par le rôle 1Le paquet installé 1 n’a pas de reçu de paquet uniqueLe paquet installé 1 ne correspond pas au reçu prévuLe paquet installé 1 ne correspond pas au reçu de la charge utileLe reçu du paquet installé 1 indique une phase invalideLe paquet installé 1 n’a pas de reçu de gestionLe paquet installé 1 a une architecture inattendue : 2L’identité du paquet installé ne correspond pas au candidat 1Le paquet installé 1 est en version 2, plus récente que la version candidate 3l’état installé pour 1 n’a pas de reçu de la plateforme. conserve les fichiers installés. impossible d’établir qui gère l’installation.le vérificateur de mise à jour 1 installé n’a pas pu être confirmé pour cette mise à jourSélection de composant invalide "1"Sélection de composant invalide "1" (pour ignorer le menu, exécute : 2 ; choix : 3)Origine de l’installateur invalide : 1Origine de bouclage invalide : 1Version de la plateforme invalide : 1Canal de diffusion invalide : 11 est déjà installé. les mises à jour se font dans l’app.1 n’est pas un répertoire d’applications disponible"1" ne fait pas partie des choix.
impossible d’écrire dans 1. télécharge l’app et déplace-la à cet emplacement avec 2il est nécessaire pour que deux installations ne puissent pas s’exécuter en même tempsil est nécessaire pour vérifier chaque téléchargementil est nécessaire pour décompresser chaque téléchargementl’installation ne provient pas de 1son pointeur courant est illisibleson pointeur courant sort de son arborescenceson reçu d’installation ne consigne pas la vérification de la signaturele schéma de son reçu d’installation n’est pas pris en chargeson reçu d’installation ne contient pas de valeur unique pour 1son reçu d’installation n’est pas un fichier lisibleson reçu d’installation ne correspond pas à une installation dans l’arborescenceson reçu d’installation est trop volumineuxson reçu d’installation indique une version invalideson reçu d’installation indique un rôle ou un état de configuration non pris en chargeson reçu d’installation n’indique aucun canal de diffusionsa commande du journal n’indique pas la version de son reçu d’installationil manque sa commande du journalil manque son répertoire de version ou son pointeur courantfichier annexe de sommes de contrôle du journalLe fichier annexe de sommes de contrôle du journal ne correspond pas à l’entrée de plateforme sélectionnéeLe fichier annexe de sommes de contrôle du journal est invalide (1)Il manque le fichier requis 1 dans le fichier annexe de sommes de contrôle du journaléchec de la désinstallation propre du journalla commande du journal ne correspond pas à l’arborescence qui la gèrele pointeur courant du journal n’appartient pas à l’installationle pointeur courant du journal est illisiblele pointeur courant du journal sort de l’arborescence qui le gèreil manque la cible courante du journalle reçu d’installation du journal ne correspond pas à l’état installél’installation du journal n’a pas abouti. consulte sa sortie ci-dessusle lanceur du journal ne correspond pas à l’état installéla version du lanceur du journal ne correspond pas à son reçuLa révision minimale d’amorçage du journal est invalideLa liste des fichiers natifs du journal ne correspond pas à l’entrée de plateforme sélectionnéeL’identité native du journal ne correspond pas à l’entrée de plateforme sélectionnéemanifeste natif du journalLe manifeste natif du journal est invalide (1)Il manque dans le manifeste natif du journal : 1Il manque le fichier requis 1 dans le manifeste natif du journalsignature native du journalla charge utile du journal contient un lien symbolique non pris en chargeLe commit de la version du journal est invalideLe champ de version 1 du journal ne correspond pas à l’entrée de plateforme sélectionnéeL’identité de la version du journal ne correspond pas à l’entrée de plateforme sélectionnéeL’empreinte du fichier de verrouillage de la version du journal est invalidemétadonnées de la version du journalLes métadonnées de la version du journal sont invalides (1)Le nom de fichier sélectionné pour le journal ne correspond pas à la route pour laquelle il a été produitLa route sélectionnée pour le journal est invalideLa configuration du journal n’a pas abouti. Consulte sa sortie ci-dessus. Une fois le problème résolu, relance la même commande 1. Si l’installation du modèle n’a pas abouti, exécute d’abord 2 3.  - journal : journal solstone (rôle : journal/cli, version : 1)
ton journal s’ouvrira dans ton navigateur. pour installer les bibliothèques de bureau dont sa fenêtre a besoin, exécute 1.ton journal s’ouvrira dans ton navigateur. pour utiliser la fenêtre du journal sur cet ordinateur, installe le paquet système solstone desktop avec son profil AppArmor.La dernière version de la plateforme est invalideLa réponse indiquant la dernière version est mal forméemacos n’a pas accepté l’app 1 téléchargéemacos n’a pas accepté l’image disque téléchargée de 1macos n’a pas accepté l’app 1 installéeimpossible de déterminer la version de macosla version 1 de macos n’est pas prise en chargela coordonnée du catalogue dans le manifeste ne correspond pas à celle demandéela valeur 1 du manifeste dépasse le nombre maximal de chiffresla valeur 1 du manifeste est invalideLe manifeste contient des clés en double (1)Il manque le champ requis 1 dans le manifesteLe canal du manifeste ne correspond pas au canal demandéLe canal du manifeste est invalideLa révision minimale de l’installateur dans le manifeste est invalideL’identifiant de la clé de plateforme dans le manifeste ne correspond pas à la référence intégréeL’identifiant de la clé de plateforme dans le manifeste est invalidela version de la plateforme dans le manifeste ne correspond pas à la coordonnée demandéela version de la plateforme dans le manifeste est invalidela version du protocole du manifeste doit être 1Le manifeste a été refusé par l’analyseur de la liste des schémas autorisés RFC 8785 (1)Le manifeste exige la révision 1 de l’installateur au minimum (révision actuelle : 2)1 est devenu indisponible pendant la vérification. Relance l’installateur.déplacer solstone pour tmux dans l’app solstone ? réponds 1 ou 2 : Redirection à plusieurs étapes ou code autre que 200 (1) renvoyé par 2L’autorité native 1 "2" ne correspond pas à la référence attendue "3:4" pour le composant desktopL’autorité native 1 "2" ne correspond pas à la référence attendue "3" pour le composant 41 nécessite une valeur1 nécessite une valeur. consulte 21 nécessite le chemin absolu d’un répertoire1 2 nécessite 3, qui est introuvable. Rien n’a changé. Pour corriger, omets 4, et l’installateur utilise son installation dans l’arborescence par défaut.Niensuite, ouvre solstone depuis le menu de tes apps. son onglet journal trouve un journal sur cet ordinateur ou accepte le lien d’association d’un journal sur un autre ordinateur.Aucun composant n’a été sélectionnéAucun composant n’a été sélectionné (pour ignorer le menu, exécute : 1 ; choix : 2)Aucun composant installé à mettre à niveau n’a été détecté1 2 ni 31. Rien n’a été supprimé de ton journal. 2 à nouveau la même commande 3 pour terminer l’installation du journal.Avis : 1Avis : 1 a été installé, mais son image disque est toujours montée.sur cet ordinateur, l’app solstone ne reçoit rien de ton écran, de ton audio ni de ton activité sur le bureau tant que tu ne les actives pas dans l’app.Une fois le problème ci-dessus résolu, exécuteune fois le problème ci-dessus résolu, exécutel’un des deux est nécessaire pour télécharger solstoneLe système d’exploitation 1 n’est pas pris en charge par solstoneou ouvre solstone depuis le menu de tes apps : son onglet journal trouve ton journal et tu t’y connectes en une pression.Origine non approuvée : 1la commande du paquet nécessite ton accord avant de s’exécuterle plan d’exécution de la commande du paquet était inutilisablela commande du paquet n’a pas été approuvéeLa base de données des paquets ne confirme pas le reçu de la charge utile pour 1L’identité de 1 dans la base de données des paquets ne correspond pas à son reçuL’utilitaire de paquets n’a pas pu préparer l’opération pour 1Échec du PING de l’utilitaire de paquetsScript de l’utilitaire de paquets introuvable à l’emplacement 1L’identité du paquet pour 1 est mal forméeles opérations sur les paquets nécessitent un accès 1. exécute 2, puis réessaie, ou utilise l’installation dans l’arborescenceles opérations sur les paquets nécessitent 1. installe-le ou utilise l’installation dans l’arborescenceLe lanceur du journal géré par le paquet est indisponiblele lanceur 1 géré par le paquet est indisponibleLa requête de paquet a renvoyé un état non pris en chargeLa requête de paquet a renvoyé un résultat d’absence mal forméLa requête de paquet a renvoyé une identité mal forméeLa requête de paquet a renvoyé une sortie mal forméeLe reçu de paquet pour 1 ne correspond pas au mode d’installation sur cet hôteLe reçu de paquet pour 1 est mal forméLa base de données des paquets ne confirme pas le reçu de paquet pour 1Le reçu de paquet n’est pas un fichier ordinaire lisibleLe paquet 1 reste installél’installation par paquet nécessite 1. installe-le ou utilise l’installation dans l’arborescenceL’état du paquet pour 1 n’a pas de reçu de gestionl’état du paquet pour 1 doit être examiné avec 2Le répertoire de la charge utile de 1 n’appartient pas à l’installationcatalogue de la plateformesignature de la plateformeaperçu terminé. rien n’a changé.aperçu terminé. rien n’a changéL’origine de l’installateur de production doit être 1Le chemin public 1 existe, mais la plateforme ne le gère pas comme lien symboliqueLe pointeur public de 1 ne correspond pas à son reçu1. la récupération est incomplète. conserve la charge utile et les reçus pour examenIl manque l’en-tête Location dans la réponse de redirection de 1Changement de schéma ou d’autorité interdit pendant la redirectionremplace 1 et 2 par l’identifiant 3 et l’adresse de cet ordinateur, puis laisse le terminal ouvert. le second port permet à un agent sur cet ordinateur de terminer la connexion depuis le navigateur de ton autre ordinateur.remplace 1 et 2 par l’identifiant 3 et l’adresse de cet ordinateur. laisse le terminal ouvert, puis ouvre 45 sur l’autre ordinateur. le second port permet à un agent sur cet ordinateur de terminer la connexion depuis ce navigateur.1 : la réponse dépasse 2 octets1 est nécessaire pour déterminer quel paquet gère l’installationExécuteexécutelance l’installateur avec le compte qui utilisera solstone, ou indique 1 et configure les services avec ce compterelance la même commande 1.exécuter cette commande du paquet ? réponds 1 ou 2le manifeste de schéma 1 ne doit pas contenir 1il manque 1 dans le manifeste de schéma 2la version du manifeste de schéma 2 doit être égale à components.journal.versionChoisis de 1 à 3, ou appuie sur 1 pour l’app journal uniquement : Choisis les composants par numéro (1–3), ou appuie sur 1 pour le journal uniquement : Choisis les composants par numéro (1–4), ou appuie sur 1 pour le journal uniquement : le binaire sélectionné est indisponible pour supprimer le service 1Les composants sélectionnés ont été désinstallésLes apps mac sélectionnées ont été installées. Ouvre-les pour terminer la configuration et recevoir les mises à jour.échec de l’opération de service 1. consulte les diagnostics ci-dessusÉchec de la suppression du service pour 1la configuration et le démarrage du service ont été ignorés (1).1 ne correspond pas pour 2 (attendu : 3, obtenu : 4)
solstone pour linux :

solstone pour mac :
impossible de déplacer solstone pour tmux dans l’app solstone ; il a été laissé en placesolstone pour tmux n’a pas encore été déplacé ; relance la mise à niveau plus tardsolstone pour tmux a été conservé ; le déplacement n’a pas été approuvésolstone pour tmux a été déplacé dans l’app solstone, mais l’ancienne installation n’a pas pu être suppriméesolstone pour tmux n’a pas été déplacé : impossible d’enregistrer un paramètre nécessairesolstone pour tmux n’a pas été déplacé dans l’app solstone. pour le déplacer, relance l’installateur avec ton compte ordinaire, sans passer par root.solstone pour tmux n’a pas été déplacé dans l’app solstone : le déplacement n’est pas encore disponible sur cet ordinateur.solstone pour tmux n’a pas été déplacé dans l’app solstone : impossible de créer 12solstone sur macos nécessite Apple SiliconCatalogue de la plateforme solstone :
solstone nécessite macos 15 ou une version ultérieureéchec de l’authentification 1le terminal fait partie de l’app solstone. choisis desktopéchec forcé de l’actualisation globale des paquets pour le testCette option s’applique seulement aux installations linuxle navigateur n’a pas pu s’ouvrir. ouvre le lien de configuration ci-dessus.le navigateur n’a pas pu s’ouvrir. exécute la commande ci-dessus.l’app de bureau est indisponible pour 1L’app 1 téléchargée a une signature de code invalideL’app 1 téléchargée a un identifiant de bundle incorrectL’app 1 téléchargée n’a pas la bonne équipe de signatureImpossible de lire l’identité de signature de l’app 1 téléchargéeL’image disque téléchargée de 1 a une signature invalideLes fichiers installés par le paquet 1 ne sont pas ceux de la version signée.L’app 1 installée a une signature de code invalideL’app 1 installée a un identifiant de bundle incorrectL’app 1 installée n’a pas la bonne équipe de signatureImpossible de lire l’identité de signature de l’app 1 installéeimpossible d’identifier le journal dans 1, donc cet installateur n’en a pas repris la gestion : 2. Rien n’a changé. Pour obtenir de l’aide, consulte 3le journal dans 1 suit le canal 2. Pour l’y garder, relance la même commande avec 3 4. Rien n’a changé.le journal dans 1 est installé en tant que 2. Pour le mettre à jour, relance la même commande avec 3 4. Rien n’a changé.le journal dans 1 a été installé par son propre installateur. Pour le supprimer avec cet installateur, lance-le d’abord avec 2 pour reprendre la gestion du journal là où il se trouve, puis supprime-le. Rien n’a changé.1. Le journal a été installé et il est prêt à l’emploi, mais l’installateur n’a pas pu le consigner. Une fois le problème ci-dessus résolu, relance la même commande 2 pour le consigner.L’installateur du journal n’a pas vérifié les fichiers existants.Le journal est installé, mais l’installation de son modèle n’a pas abouti. Rien n’a été supprimé de ton journal. Pour la terminer, exécute : 1 2, puis 31. Le journal n’a pas été installé, donc 2 à nouveau la même commande 3.L’installateur des apps mac ne supprime aucune appL’installateur des apps mac utilise le canal de diffusion actuelLes apps mac se mettent à jour toutes seules. Ouvre chaque app pour la mettre à jourLa redirection du téléchargement mac est mal forméeLe téléchargement mac a été redirigé hors de son canal de diffusion approuvéLa base de données des paquets indique un élément autre qu’un fichier pour le paquet 1 : 2.1le paquet 2 ne correspond pas à la version signée.Le paquet 1 sur cet ordinateur est destiné à 2, et cette version à 3.Le paquet 1 sur cet ordinateur, en version 2, est plus récent que cette version.Le paquet 1 n’est pas entièrement installé sur cet ordinateur. Vérifie-le d’abord avec 2.le paquet 1 sur cet ordinateur se met désormais à jour avec cet installateur.l’app solstone ne peut pas encore démarrer sur cet ordinateur, car il lui manque des bibliothèques1. installe-les avec 2, puis relance la même commande.l’app solstone n’a pas pu reprendre la gestion de solstone pour tmux : 1l’app solstone n’a pas pu reprendre la gestion de solstone pour tmux (code de sortie 1)la version sélectionnée ne correspond pas à son reçu d’installationla version sélectionnée ne correspond pas à son fichier de versionla version sélectionnée comporte une entrée d’empreinte invalidela version sélectionnée n’a pas d’entrée 1la version sélectionnée n’est pas un vrai répertoireouvre ensuite solstone depuis le menu de tes apps : son onglet journal trouve ton journal et tu t’y connectes en une pression.exécute ensuite 1 2 sur cet ordinateur pour afficher un lien. ouvre ce lien sur l’autre ordinateur dans la minute.cet ordinateur contient une deuxième installation du journal dans 1, créée par l’installateur du journal, donc cet installateur ne modifiera aucune des deux. Rien n’a changé. Pour obtenir de l’aide, consulte 21. cet installateur n’a pas pu remettre son reçu d’installation à l’emplacement 21 Cet installateur n’en a pas repris la gestion. Rien n’a changé.1. Cet installateur n’a pas repris la gestion de ton journal. Ton journal fonctionne comme avant, dans 2. 3 la même commande 4 pour réessayer.cette opération installe l’app solstone, y transfère solstone pour tmux, puis supprime solstone pour tmux. ce qui est encore en attente va dans ton journal via l’app solstone. ce qui ne peut pas y aller reste sur cet ordinateur.cette opération transfère solstone pour tmux dans l’app solstone, puis supprime solstone pour tmux. ce qui est encore en attente va dans ton journal via l’app solstone. ce qui ne peut pas y aller reste sur cet ordinateur. si l’app solstone n’est pas encore associée, elle s’associe au journal qu’utilise solstone pour tmux.Cette version ne peut pas vérifier le programme du journal installé. Pour vérifier l’installation actuelle, utilise l’installateur du journal depuis 1 avec le préfixe, le rôle et la version installée indiqués dans le reçu d’installation.Cette version n’a pas d’inventaire des fichiers du paquet 1.L’inventaire des fichiers du paquet 1 dans cette version est inutilisable.L’empreinte de l’artefact tmux est invalideIl manque 1 dans l’artefact tmuxLe tableau des artefacts tmux est invalidemanifeste des sommes de contrôle de tmuxLe manifeste des sommes de contrôle de tmux est invalide (1)Il manque dans le manifeste des sommes de contrôle de tmux : 1signature des sommes de contrôle de tmuxL’empreinte de l’exécutable tmux est invalideL’identité de l’exécutable tmux ne correspond pas à l’entrée de plateforme sélectionnéeL’identité native de tmux ne correspond pas à l’entrée de plateforme sélectionnéeL’empreinte de l’artefact tmux sélectionné ne correspond pas aux sommes de contrôle signéesLe nom de fichier sélectionné pour tmux ne correspond pas à la route pour laquelle il a été produitLa route sélectionnée pour tmux est invalide  - tmux : intégration solstone pour tmux (rôle : tmux, version : 1)
Le commit source de tmux est invalideL’artefact cible de tmux ne correspond pas à l’entrée de plateforme sélectionnéemanifeste cible de tmuxLe manifeste cible de tmux comporte des doublons parmi les artefacts sélectionnésL’empreinte du manifeste cible de tmux ne correspond pas aux sommes de contrôle signéesLe manifeste cible de tmux est invalide (1)Il manque dans le manifeste cible de tmux : 1L’artefact sélectionné manque dans le manifeste cible de tmuxLa cible tmux ne prend pas en charge 1pour ajouter l’app solstone sur cet ordinateur, exécute :pour terminer la configuration, ouvre l’adresse de ton journal en ajoutant 1 à la fin, généralement 2.pour recevoir les mises à jour via l’outil de mise à jour de ton système, ajoute le dépôt solstone : 1Impossible d’écrire dans le répertoire des reçus de l’arborescence 1Le reçu de l’arborescence pour 1 contient un chemin d’exécutable dangereuxLe reçu de l’arborescence pour 1 contient une cible dangereuseLe reçu de l’arborescence pour 1 ne correspond pas à l’état installéle reçu de l’arborescence pour 1 indique une politique de service invalideLe reçu de l’arborescence pour 1 est incompletle reçu de l’arborescence pour 1 n’indique aucune politique de serviceLe reçu de l’arborescence pour 1 sort du périmètre des chemins qu’il gèreLe chemin du reçu de l’arborescence ne correspond pas à un fichier ordinaire lisibleLe chemin du reçu de l’arborescence 1 ne correspond pas à un fichier ordinaireL’état de l’arborescence pour 1 a changé avant l’installationL’état de l’arborescence pour 1 n’a pas de reçu de gestionL’état de l’arborescence pour 1 est incompletle paquet non configuré 1 ne correspond pas à l’installation en attentele paquet non configuré 1 ne correspond à aucune installation en attente. examine 2désinstallation terminée.Le gestionnaire de désinstallation a échoué pour 1Il manque le gestionnaire de désinstallation pour 1Argument inconnu : 1Mode inconnu : 1Composant non reconnu : 1Composant mac non reconnu : 1Architecture non prise en charge pour l’app de bureau : 1Architecture non prise en charge pour tmux : 11 non pris en charge : 2Schéma d’URL non pris en charge : 1mise à niveau terminée.L’URL contient un fragment interdit : 1L’URL contient des informations utilisateur interdites : 1pour utiliser les apps dans ce shell : 1Il manque dans le manifeste la variante 1 de 2 sur 3Vérifie l’installation du journal avant de la supprimer.n’a été trouvén’a pas été trouvé1 n’a pas été déplacé à sa destinationsans reçu de cet installateur, donc cet installateur n’y touchera pas. Rien n’a changé.ton journal et l’app solstone se mettent à jour automatiquement : une fois par jour, chacun vérifie s’il existe une nouvelle version et l’installe en arrière-plan. ton journal ne redémarre jamais tout seul. la nouvelle version se lance à son prochain démarrage. pour désactiver cette option : 1ton journal se met désormais à jour avec cet installateur, là où il se trouve : 1ton journal se met à jour automatiquement : une fois par jour, il vérifie s’il existe une nouvelle version et l’installe en arrière-plan. la nouvelle version se lance au prochain démarrage de ton journal. pour désactiver cette option : 11. Ton journal a été mis à jour là où il se trouve, dans 2, mais cet installateur n’en a pas repris la gestion. Une fois le problème ci-dessus résolu, relance la même commande 3.ton gestionnaire de paquets
SOLSTONE_PACK_fr
}
_sol_load_pt_BR() {
    _sol_pack_load <<'SOLSTONE_PACK_pt_BR'
  1) tudo o que está disponível (journal, desktop)
  1) tudo o que está disponível (journal, desktop, tmux)
  1) app do diário e app solstone
  2) só o app do diário
  2) só o journal
  3) só o desktop
  3) só o app solstone
  3) só o app solstone (inclui o terminal, com ou sem desktop)
  4) só o tmux
um diretório pessoal é necessário para executar o instaladorUm diário já está instalado 1 Para ajuda, veja 2Um diário já está instalado a partir de um pacote 1 ou 2 3 Para removê-lo com este instalador, execute este instalador com 4 primeiro, o que o registra, e depois remova-o.Um diário já está instalado a partir de um pacote 1 ou 2 3 Para atualizá-lo com este instalador, execute-o com 4.Um diário já está instalado em 1 2Um diário já está instalado em 1 2 Para concluir ou atualizar esse diário, execute: 3um pacote do diário também está instalado neste computadordepois da configuração, abra 12 e escolha parear um dispositivo para criar o link de pareamento dele.depois da configuração, execute 1 2 e escolha parear um dispositivo para criar o link de pareamento dele.depois da configuração, execute 1 2 neste computador, abra o link no outro computador dentro de um minuto e escolha parear um dispositivo para criar o link de pareamento dele.Todos os componentes selecionados foram instaladosum comprovante de pacote vazio foi deixado em 1
uma instalação existente do diário usa a inicialização de baixo nível do journal; atualize-a com 1 21 2, e 3. Nada foi alterado. Para corrigir: 4, depois execute o instalador de novo.Outra instalação da plataforma segura a trava da árvore em 11 apareceu durante a instalação; nada foi substituídoA arquitetura 1 não é aceita pela plataforma solstoneComponentes de mac disponíveis: app do diário, app solstoneA versão do contrato de inicialização 1 não é aceita (exige >= 2)A revisão de inicialização 1 não é aceita (exige >= 2)1 não pode ser combinado com 2 ou 31 não pode conter caracteres de controleNão é possível instalar journal e cli ao mesmo tempo (origem ambígua)escolha o que instalar com 1 2, 3, 4, 5 ou 6. por exemplo: 7escolha o que instalar com 1 2, 3, 4 ou 5. por exemplo: 6escolha 1 ou 2O componente 1 é reivindicado pela rota da árvore e pela rota do pacoteO componente 1 não está instalado; a atualização não instala nada novoO componente 1 está sob posse do pacoteO componente 1 está sob posse da árvore1 contém sintaxe de shell ou de caminho não aceitaNão foi possível publicar de forma atômica o ponteiro atual de 1Não foi possível publicar de forma atômica o ponteiro público de 1Não foi possível publicar de forma atômica o comprovante de instalação da árvoreNão foi possível criar um diretório de preparação protegido em 1Não foi possível criar o destino do componente 1Não foi possível criar o diretório público de binários 1Não foi possível criar o espaço de trabalho do instaladorNão foi possível criar o diretório do comprovante da árvore 1Não foi possível desanexar a imagem de disco 1 verificadaNão foi possível descartar o comprovante de desinstalação da árvore vazioNão foi possível baixar e verificar 1. Verifique a conexão ou 2, depois tente novamente.não foi possível baixar de 1; verifique se há erros acima e tente novamenteNão foi possível extrair 1 para o destino endereçado por conteúdoNão foi possível extrair o arquivo compactado 1 verificado.Não foi possível instalar 1 em 2Não foi possível guardar uma cópia do comprovante de instalação antes de assumir o diário. Nada foi alterado.Não foi possível tornar 1 executávelNão foi possível tornar o manipulador de instalação 1 executávelNão foi possível tornar o manipulador de desinstalação 1 executávelNão foi possível montar a imagem de disco 1 baixadaNão foi possível preparar um ponto de montagem para 1não foi possível preparar o ambiente de execução do instaladorNão foi possível preservar a seção do comprovante do pacotenão foi possível preservar a seção do comprovante do pacote para 1Não foi possível preservar a seção do comprovante do pacote para 1Não foi possível preservar a seção do comprovante 1Não foi possível preservar a seção inalterada do comprovante 1Não foi possível proteger o espaço de trabalho do instaladorNão foi possível publicar o comprovante do pacoteNão foi possível publicar o comprovante de desinstalação do pacotenão foi possível publicar o comprovante atualizado do pacoteNão foi possível publicar o cabeçalho do comprovante do pacoteNão foi possível publicar o cabeçalho do comprovante da árvoreNão foi possível publicar o comprovante de desinstalação da árvoreNão foi possível consultar o pacote 1Não foi possível consultar a identidade do pacote para 1Não foi possível ler 1Não foi possível ler a identidade do pacote para 1Não foi possível ler o comprovante do pacoteNão foi possível ler os arquivos que o pacote 1 instalou.Não foi possível registrar o ponteiro ausente 1Não foi possível registrar o caminho existente 1Não foi possível registrar o ponteiro existente 1não foi possível registrar o estado de 1Não foi possível registrar a instalação pendente do journalNão foi possível remover o comprovante da árvore concluído1; não foi possível remover a carga incompleta em 2Não foi possível remover os ponteiros de posse do journalNão foi possível remover as versões da carga do journalnão foi possível remover o pacote 1; verifique a saída acimaNão foi possível remover o ponteiro atual de 1Não foi possível remover as linhas de 1 do journal dos seus arquivos de inicialização do shellNão foi possível remover a carga 1Não foi possível remover o ponteiro público de 1Não foi possível reter o estado do comprovante do pacotenão foi possível reter o estado do comprovante do pacoteNão foi possível preparar o ponteiro atual de 1não foi possível preparar o estado de reversão do manipuladorNão foi possível preparar 1 em 2não foi possível preparar o ambiente de execução do instaladorNão foi possível preparar o comprovante de componente do pacoteNão foi possível preparar o comprovante do pacoteNão foi possível preparar a leitura do comprovante do pacoteNão foi possível preparar o estado de reversão do ponteiroNão foi possível preparar o ponteiro público de 1não foi possível preparar o comprovante atualizado do pacotenão foi possível preparar a reversão do serviço para 1não foi possível preparar o estado de reversão do serviçoNão foi possível preparar o cabeçalho do comprovante do pacoteNão foi possível preparar o comprovante pendente do journalNão foi possível preparar a seção do comprovante 1Não foi possível preparar o comprovante de instalação da árvoreNão foi possível preparar o cabeçalho do comprovante da árvoreNão foi possível preparar o comprovante de desinstalação da árvoreNão foi possível verificar os arquivos 1 instalados em relação à versão assinada. Instale uma versão mais nova.não foi possível escrever o ambiente de execução do instaladorA verificação criptográfica falhou para 11 é necessário para instalar os apps de macO caminho atual de 1 existe, mas não é um link simbólico gerenciado pela plataformaO ponteiro atual de 1 não corresponde ao comprovante deleO digest do artefato do desktop é inválidoFalta 1 no membro de artefato do desktopO array de artefatos do desktop é inválidoO digest do Cargo.lock do desktop é inválidoO artefato nativo do desktop não corresponde à entrada de plataforma selecionadaA identidade nativa do desktop não corresponde à entrada de plataforma selecionadamanifesto nativo do desktopO manifesto nativo do desktop contém artefatos selecionados duplicadosO manifesto nativo do desktop é inválido (1)Falta 1 no manifesto nativo do desktopFalta o artefato selecionado no manifesto nativo do desktopO valor de 1 do manifesto nativo do desktop não é aceitoassinatura nativa do desktopO nome de arquivo selecionado do desktop não corresponde ao caminho de geraçãoA rota selecionada do desktop é inválida  - desktop: solstone Desktop (papel: desktop, versão: 1)
O commit de origem do desktop é inválidoimagem de disco do 1o solstone só atualiza para a frente (1 é mais antigo que 2). nada foi alterado. se você passou 3, execute o instalador de novo sem isso para instalar a versão mais recente.downloado download de 1 falhou; verifique se há erros acima e tente novamentebaixando 11 é necessário para comparar versões de pacote Debian1 é necessário para detectar a posse do pacoteO executável de 1 não corresponde ao comprovante deleO executável de 1 não tem posse registradaO executável 1 não foi encontrado na árvore descompactadaEsperava-se um pacote de aplicativo em 1Não foi possível baixar 1Uma raiz de pacote fictícia é necessária para o journal setup1 do pacote 2 não corresponde à versão assinada.conclua a configuração: 1 2conclua a configuração: 12conclua a configuração no navegador que acabou de abrir. se você fechá-lo, execute: 1 2de outro computador, encaminhe as portas do diário por 1:1 do pacote 2 está ausente ou não é um arquivo comum.não foi possível instalar o pacote 1; verifique a saída acimao esquema 1 só é permitido para hosts de loopback: 21 status 2 de 31 status 2 ao baixar 3host 1 não aprovado: 2Falha injetada antes da publicação do ponteiro atualInterrupção injetada da desinstalação da árvoreinstalação concluída.diretório de instalação: 1O manipulador de instalação falhou para 1Falta o manipulador de instalação para 1O comprovante de instalação de 1 tem o papel erradoO comprovante de instalação de 1 está malformadoO comprovante de instalação tem posse duplicada para 1O comprovante de instalação não é um arquivo comum legívelinstalação interrompida; nenhum app existente foi substituídoinstalação interrompida; preserve os arquivos instalados e os comprovantes antes de tentar novamentea instalação foi interrompidaExistem arquivos instalados sem um comprovante de posseO pacote do diário instalado pertence ao papel 1O pacote instalado 1 não tem um comprovante de pacote únicoO pacote instalado 1 não corresponde ao comprovante pretendidoO pacote instalado 1 não corresponde ao comprovante da cargaO pacote instalado 1 tem uma fase de comprovante inválidaO pacote instalado 1 não tem comprovante de posseO pacote instalado 1 tem a arquitetura inesperada 2A identidade do pacote instalado não correspondeu à candidata 1A versão 2 do pacote instalado 1 é mais nova que a candidata 3o estado instalado de 1 não tem comprovante da plataforma; preserve os arquivos instalados; a posse da plataforma não pode ser estabelecidanão foi possível confirmar o verificador de atualização 1 instalado para esta atualizaçãoSeleção de componente inválida '1'Seleção de componente inválida '1' (para pular o menu, execute: 2; opções: 3)Origem do instalador inválida: 1Origem de loopback inválida: 1Versão da plataforma inválida: 1Faixa de lançamento inválida: 11 já está instalado; as atualizações ficam dentro do app.1 não é um diretório de aplicativos disponível'1' não é uma das opções.
1 não é gravável; baixe o app e mova-o para lá com 2ele é necessário para que duas instalações não sejam executadas ao mesmo tempoele é necessário para verificar cada downloadele é necessário para descompactar cada downloadele não foi instalado a partir de 1o ponteiro atual dele está ilegívelo ponteiro atual dele sai da própria árvoreo comprovante de instalação dele não registra a verificação de assinaturao comprovante de instalação dele tem um esquema não aceitoo comprovante de instalação dele não tem um único 1o comprovante de instalação dele não é um arquivo legívelo comprovante de instalação dele não é de uma instalação em árvoreo comprovante de instalação dele é grande demaiso comprovante de instalação dele registra uma versão inválidao comprovante de instalação dele registra um papel ou um estado de configuração não aceitoo comprovante de instalação dele não registra faixa de lançamentoo comando journal dele não informa a versão registrada no comprovante de instalaçãofalta o comando journal delefalta o diretório de versão dele ou o ponteiro atualarquivo acompanhante de checksum do journalO arquivo acompanhante de checksum do journal não corresponde à entrada de plataforma selecionadaO arquivo acompanhante de checksum do journal é inválido (1)Falta o arquivo obrigatório 1 no arquivo acompanhante de checksum do journala desinstalação limpa do journal falhouo comando journal não corresponde à árvore sob posse deleo ponteiro atual do journal não tem posse registradao ponteiro atual do journal está ilegívelo ponteiro atual do journal sai da árvore sob posse delefalta o destino atual do journalo comprovante de instalação do journal não corresponde ao estado instaladoa instalação do journal não terminou; veja a saída dele acimao iniciador do journal não corresponde ao estado instaladoa versão do iniciador do journal não corresponde ao comprovante deleA revisão mínima de inicialização do journal é inválidaO mapa de arquivos nativo do journal não corresponde à entrada de plataforma selecionadaA identidade nativa do journal não corresponde à entrada de plataforma selecionadamanifesto nativo do journalO manifesto nativo do journal é inválido (1)Falta 1 no manifesto nativo do journalFalta o arquivo obrigatório 1 no manifesto nativo do journalassinatura nativa do journala carga do journal contém um link simbólico não aceitoO commit de lançamento do journal é inválidoO campo de lançamento 1 do journal não corresponde à entrada de plataforma selecionadaA identidade de lançamento do journal não corresponde à entrada de plataforma selecionadaO digest do lock de lançamento do journal é inválidometadados de lançamento do journalOs metadados de lançamento do journal são inválidos (1)O nome de arquivo selecionado do journal não corresponde ao caminho de geraçãoA rota selecionada do journal é inválidaO journal setup não terminou; veja a saída dele acima. Quando o problema estiver corrigido, execute o mesmo comando 1 de novo. Se a instalação do modelo não terminou, execute 2 3 primeiro.  - journal: solstone Journal (papel: journal/cli, versão: 1)
o seu diário vai abrir no navegador. para instalar as bibliotecas de desktop da janela dele, execute 1.o seu diário vai abrir no navegador. para usar a janela do diário neste computador, instale o pacote de sistema do desktop solstone com o perfil AppArmor dele.A versão mais recente da plataforma é inválidaA resposta da versão mais recente está malformadao macos não aceitou o 1 baixadoo macos não aceitou a imagem de disco 1 baixadao macos não aceitou o 1 instaladonão foi possível determinar a versão do macosa versão 1 do macos não é aceitaa coordenada de catálogo do manifesto não corresponde à coordenada pedidao campo 1 do manifesto excede o máximo de dígitoso campo 1 do manifesto é inválidoO manifesto contém chaves duplicadas (1)Falta o campo obrigatório 1 no manifestoA faixa do manifesto não corresponde à faixa pedidaA faixa do manifesto é inválidaA revisão mínima do instalador no manifesto é inválidaO identificador da chave de plataforma do manifesto não corresponde ao pin embutidoO identificador da chave de plataforma do manifesto é inválidoa versão de plataforma do manifesto não corresponde à coordenada pedidaa versão de plataforma do manifesto é inválidaa versão do protocolo do manifesto precisa ser 1Manifesto rejeitado pelo analisador de lista de permissão do esquema RFC 8785 (1)O manifesto exige a revisão mínima do instalador 1 (o instalador atual é a revisão 2)1 ficou indisponível durante a verificação. Execute o instalador de novo.mover o solstone for tmux para dentro do app solstone? responda 1 ou 2: Redirecionamento de vários saltos ou código diferente de 200 (1) de 2O 1 '2' da autoridade nativa não corresponde ao pin esperado '3:4' para o componente desktopO 1 '2' da autoridade nativa não corresponde ao pin esperado '3' para o componente 41 precisa de um valor1 precisa de um valor; veja 21 precisa de um diretório absoluto1 2 precisa de 3, que não foi encontrado. Nada foi alterado. Para corrigir: deixe 4 de fora, e o instalador usa a rota da árvore padrão.Nema seguir: abra o solstone no menu de apps. a aba do diário encontra um diário neste computador, ou aceita um link de pareamento de um diário em outro computador.Nenhuma seleção de componente foi feitaNenhuma seleção de componente foi feita (para pular o menu, execute: 1; opções: 2)Nenhum componente instalado foi detectado para atualização1 2 nem 31. Nada no seu diário foi removido. 2 o mesmo comando 3 de novo, e ele vai concluir a instalação do diário.Aviso: 1Aviso: 1 foi instalado, mas a imagem de disco dele continua montada.neste computador o app solstone não recebe a sua tela, o seu áudio nem a atividade na área de trabalho até você ativá-los no app.Quando o problema acima estiver corrigido, executequando o problema acima estiver corrigido, executeum deles é necessário para baixar o solstoneO sistema operacional 1 não é aceito pelo solstoneou abra o solstone no menu de apps: a aba do diário encontra o seu diário, e um toque conecta.A origem não está aprovada: 1o comando de pacote precisa de aprovação antes de poder ser executadoo plano do comando de pacote não pôde ser usadoo comando de pacote não foi aprovadoA base de pacotes não confirma o comprovante da carga para 1A identidade na base de pacotes para 1 não corresponde ao comprovante delaO auxiliar de pacote não conseguiu planejar o pacote 1O PING do auxiliar de pacote falhouO script do auxiliar de pacote não foi encontrado em 1A identidade do pacote para 1 está malformadaas operações de pacote precisam de acesso 1; execute 2, depois tente novamente, ou use a rota da árvoreas operações de pacote precisam de 1; instale-o ou use a rota da árvoreO iniciador do journal sob posse do pacote está indisponívelo iniciador 1 sob posse do pacote está indisponívelA consulta de pacote devolveu um estado não aceitoA consulta de pacote devolveu uma ausência malformadaA consulta de pacote devolveu uma identidade malformadaA consulta de pacote devolveu uma saída malformadaO comprovante do pacote para 1 não corresponde a esta rota de hostO comprovante do pacote para 1 está malformadoO comprovante do pacote para 1 não é confirmado pela base de pacotesO comprovante do pacote não é um arquivo comum legívelO pacote 1 continua instaladoa rota do pacote exige 1; instale-o ou use a rota da árvoreO estado do pacote para 1 não tem comprovante de posseo estado do pacote para 1 precisa de inspeção com 2O diretório da carga de 1 não tem posse registradacatálogo da plataformaassinatura da plataformaprévia concluída; nenhuma alteração foi feita.prévia concluída; nenhuma alteração foi feitaA origem do instalador de produção precisa ser 1O caminho público 1 existe, mas não é um link simbólico gerenciado pela plataformaO ponteiro público de 1 não corresponde ao comprovante dele1; a recuperação está incompleta; preserve a carga e os comprovantes para inspeçãoA resposta de redirecionamento de 1 não tem o cabeçalho LocationMudança de esquema ou de autoridade no redirecionamento é proibidasubstitua 1 e 2 pelo login 3 e pelo endereço deste computador, e mantenha esse terminal aberto. a segunda porta deixa um agente neste computador concluir a conexão a partir do navegador do outro computador.substitua 1 e 2 pelo login 3 e pelo endereço deste computador. mantenha esse terminal aberto e depois abra 45 no outro computador. a segunda porta deixa um agente neste computador concluir a conexão a partir desse navegador.a resposta de 1 excede 2 bytes1 é necessário para detectar a posse do pacoteExecuteexecuteexecute o instalador como a pessoa que vai usar o solstone, ou passe 1 e configure os serviços como essa pessoaexecute o mesmo comando 1 de novo.executar este comando de pacote? responda 1 ou 2o manifesto de esquema 1 não pode conter 1falta 1 no manifesto de esquema 2a versão do manifesto de esquema 2 precisa ser igual a components.journal.versionSelecione 1-3, ou pressione 1 só para o app do diário: Selecione os componentes pelo número (1-3), ou pressione 1 só para o journal: Selecione os componentes pelo número (1-4), ou pressione 1 só para o journal: o binário selecionado está indisponível para a remoção do serviço 1Os componentes selecionados foram desinstaladosOs apps de mac selecionados foram instalados. Abra-os para concluir a configuração e receber atualizações.a operação do serviço 1 falhou; veja os diagnósticos acimaA remoção do serviço falhou para 1a configuração e o início do serviço foram pulados (1).1 não confere para 2 (esperado 3, obtido 4)
solstone para linux:

solstone para mac:
não foi possível mover o solstone for tmux para dentro do app solstone; ele foi deixado no lugaro solstone for tmux ainda não foi movido; execute a atualização de novo mais tardeo solstone for tmux foi mantido; a mudança não foi aprovadao solstone for tmux foi movido para dentro do app solstone, mas não foi possível remover a instalação antigao solstone for tmux não foi movido: não foi possível salvar uma configuração de que ele precisao solstone for tmux não foi movido para dentro do app solstone. para movê-lo, execute este instalador na sua própria conta, não como root.o solstone for tmux não foi movido para dentro do app solstone: a mudança ainda não está disponível neste computador.o solstone for tmux não foi movido para dentro do app solstone: não foi possível criar 12o solstone no macos exige Apple SiliconCatálogo da plataforma solstone:
o solstone exige macos 15 ou posteriora autenticação de 1 falhouo terminal faz parte do app solstone; escolha desktopo gancho de teste forçou a falha da atualização global do pacoteEssa opção vale só para instalações linuxnão foi possível abrir o navegador. abra o link de configuração acima.não foi possível abrir o navegador. execute o comando acima.o app para computador não está disponível para 1O 1 baixado tem uma assinatura de código inválidaO 1 baixado tem o identificador de pacote erradoO 1 baixado tem a equipe de assinatura erradaNão foi possível ler a identidade de assinatura do 1 baixadoA imagem de disco 1 baixada tem uma assinatura inválidaOs arquivos que o pacote 1 instalou não são os arquivos da versão assinada.O 1 instalado tem uma assinatura de código inválidaO 1 instalado tem o identificador de pacote erradoO 1 instalado tem a equipe de assinatura erradaNão foi possível ler a identidade de assinatura do 1 instaladonão foi possível identificar o diário em 1, então este instalador não o assumiu: 2. Nada foi alterado. Para ajuda, veja 3o diário em 1 segue a faixa 2. Para mantê-lo lá, execute o mesmo comando de novo com 3 4. Nada foi alterado.o diário em 1 está instalado como 2. Para atualizá-lo, execute o mesmo comando de novo com 3 4. Nada foi alterado.o diário em 1 foi instalado pelo próprio instalador do diário. Para removê-lo com este instalador, execute este instalador com 2 primeiro, o que assume o diário onde ele está, e depois remova-o. Nada foi alterado.1; o diário foi instalado e está pronto para uso, mas este instalador não conseguiu registrar isso. Quando o problema acima estiver corrigido, execute o mesmo comando 2 de novo para registrá-lo.O instalador do Journal não verificou os arquivos existentes.O diário está instalado, mas a instalação do modelo dele não terminou. Nada no seu diário foi removido. Para concluí-la, execute: 1 2, depois 31. O diário não foi instalado, então 2 o mesmo comando 3 de novo.O instalador de apps de mac não remove appsO instalador de apps de mac usa o canal de lançamento atualOs apps de mac se atualizam; abra cada app para atualizá-loO redirecionamento do download do mac está malformadoO download do mac foi redirecionado para fora do canal de lançamento aprovadoA base de pacotes lista algo que não é um arquivo para o pacote 1: 2.1o pacote 2 não corresponde à versão assinada.O pacote 1 neste computador é para 2, e esta versão é para 3.O pacote 1 neste computador, 2, é mais novo que esta versão.O pacote 1 neste computador não está totalmente instalado. Verifique-o com 2 primeiro.o pacote 1 neste computador agora se atualiza com este instalador.o app solstone ainda não pode iniciar neste computador, porque precisa de bibliotecas que não estão instaladas1. instale-as com 2 e depois execute o mesmo comando de novo.o app solstone não pôde assumir o solstone for tmux: 1o app solstone não pôde assumir o solstone for tmux (saída 1)a versão que ele seleciona não corresponde ao comprovante de instalação delea versão que ele seleciona não corresponde ao registro de lançamento delea versão que ele seleciona tem um registro de digest inválidoa versão que ele seleciona não tem registro de 1a versão que ele seleciona não é um diretório realdepois abra o solstone no menu de apps: a aba do diário encontra o seu diário, e um toque conecta.depois execute 1 2 neste computador para exibir um link. abra esse link no outro computador em até um minuto.este computador tem uma segunda instalação do diário em 1, do próprio instalador do diário, então este instalador não vai alterar nenhuma das duas. Nada foi alterado. Para ajuda, veja 21; este instalador não conseguiu repor o comprovante de instalação dele em 21 Este instalador não o assumiu. Nada foi alterado.1. Este instalador não assumiu o seu diário, e ele funciona como antes, em 2. 3 o mesmo comando 4 para tentar novamente.isto instala o app solstone, move o solstone for tmux para dentro dele e remove o solstone for tmux. o que ainda está aguardando vai para o seu diário pelo app solstone, e o que não puder ir fica neste computador.isto move o solstone for tmux para dentro do app solstone e remove o solstone for tmux. o que ainda está aguardando vai para o seu diário pelo app solstone, e o que não puder ir fica neste computador. se o app solstone ainda não estiver pareado, ele pareia com o diário que o solstone for tmux usa.Esta versão não pode verificar o programa do diário instalado. Para verificar a instalação atual, use o instalador do diário de 1 com o prefixo instalado, o papel e a versão do diário do comprovante de instalação dele.Esta versão não tem inventário de arquivos para o pacote 1.O inventário de arquivos desta versão para o pacote 1 não pode ser usado.O digest do artefato do tmux é inválidoFalta 1 no membro de artefato do tmuxO array de artefatos do tmux é inválidomanifesto de checksum do tmuxO manifesto de checksum do tmux é inválido (1)Falta 1 no manifesto de checksum do tmuxassinatura de checksum do tmuxO digest do executável do tmux é inválidoA identidade do executável do tmux não corresponde à entrada de plataforma selecionadaA identidade nativa do tmux não corresponde à entrada de plataforma selecionadaO digest do artefato selecionado do tmux não corresponde aos checksums assinadosO nome de arquivo selecionado do tmux não corresponde ao caminho de geraçãoA rota selecionada do tmux é inválida  - tmux: solstone Tmux Integration (papel: tmux, versão: 1)
O commit de origem do tmux é inválidoO artefato target do tmux não corresponde à entrada de plataforma selecionadamanifesto target do tmuxO manifesto target do tmux contém artefatos selecionados duplicadosO digest do manifesto target do tmux não corresponde aos checksums assinadosO manifesto target do tmux é inválido (1)Falta 1 no manifesto target do tmuxFalta o artefato selecionado no manifesto target do tmuxO valor de 1 do target do tmux não é aceitopara adicionar o app solstone neste computador, execute:para concluir a configuração, abra o endereço do seu diário com 1 no fim, em geral 2.para receber atualizações pelo atualizador do sistema, adicione o repositório do solstone: 1O diretório do comprovante da árvore 1 não é gravávelO comprovante da árvore de 1 contém um caminho de executável inseguroO comprovante da árvore de 1 contém um destino inseguroO comprovante da árvore de 1 não corresponde ao estado instaladoo comprovante da árvore de 1 tem uma política de serviço inválidaO comprovante da árvore de 1 está incompletofalta a política de serviço no comprovante da árvore de 1O comprovante da árvore de 1 sai dos caminhos sob posse deleO caminho do comprovante da árvore não é um arquivo comum legívelO caminho do comprovante da árvore 1 não é um arquivo comumO estado da árvore de 1 mudou antes da instalaçãoO estado da árvore de 1 não tem comprovante de posseO estado da árvore de 1 está incompletoo pacote não configurado 1 não corresponde à instalação pendenteo pacote não configurado 1 não tem uma instalação pendente correspondente; inspecione 2desinstalação concluída.O manipulador de desinstalação falhou para 1Falta o manipulador de desinstalação para 1Argumento desconhecido: 1Rota desconhecida: 1Componente não reconhecido: 1Componente de mac não reconhecido: 1Arquitetura não aceita para Desktop: 1Arquitetura não aceita para Tmux: 11 não aceito: 2Esquema de URL não aceito: 1atualização concluída.A URL contém um fragmento proibido: 1A URL contém userinfo proibido: 1para usar os apps neste shell: 1Falta a variante 1 para 2 em 3 no manifestoVerifique a instalação do Journal antes de removê-la.foi encontradonão foi encontrado1 não foi movido para o lugarsem o registro deste instalador, então este instalador não vai alterá-lo. Nada foi alterado.o seu diário e o app solstone se atualizam: uma vez por dia eles buscam uma nova versão e a instalam em segundo plano. o seu diário nunca reinicia sozinho; a nova versão começa na próxima vez que ele iniciar. para desativar isto: 1o seu diário agora se atualiza com este instalador, de onde ele está: 1o seu diário se atualiza: uma vez por dia ele busca uma nova versão e a instala em segundo plano. a nova versão começa na próxima vez que o seu diário iniciar. para desativar isto: 11. O seu diário foi atualizado onde ele está, em 2, mas este instalador não o assumiu. Quando o problema acima estiver corrigido, execute o mesmo comando 3 de novo.seu gerenciador de pacotes
SOLSTONE_PACK_pt_BR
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
        en-US|es-419|de|it|te|th|hi|my|zh-Hans|fr|pt-BR) ;;
        *) _sol_pack_want=en-US ;;
    esac
    if [ "${_sol_pack_loaded:-}" != "$_sol_pack_want" ]; then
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
        esac
        _sol_pack_loaded=$_sol_pack_want
    fi
    _sol_pack_select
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
            report_exit "refusal" "unknown-argument" "$(solstone_msg 468 "$OPT_ROUTE")"
            ;;
    esac
    if [ "$OPT_ROUTE_EXPLICIT" -eq 1 ] && [ "$OPT_ROUTE" != tree ] && ! package_tools_faked; then
        for package_tool in $(package_route_tools); do
            command -v "$package_tool" >/dev/null 2>&1 \
                || report_exit refusal missing-package-tool "$(solstone_msg 280 "--route" "$OPT_ROUTE" "$package_tool" "--route")"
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

    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json" "$manifest_file" 4194304 "$(solstone_msg 323)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json" "$manifest_file" "$RESOLVED_VERSION"
    fetch_file_with_redirect_check "${OPT_ORIGIN}/solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json.minisig" "$manifest_sig" 16384 "$(solstone_msg 324)"
    verify_pq_target "solstone/${OPT_LANE}/${RESOLVED_VERSION}/platform.json.minisig" "$manifest_sig"

    verify_minisign_signature "$manifest_file" "$manifest_sig" "$PLATFORM_PUBKEY"

    manifest_dir="${SCRATCH_DIR}/manifest"
    mkdir -p "$manifest_dir"

    awk_stderr="${SCRATCH_DIR}/awk.err"
    if ! awk -v schema_mode=platform -v out_dir="$manifest_dir" -f "${SCRATCH_DIR}/parse_manifest.awk" "$manifest_file" 2>"$awk_stderr"; then
        awk_err_msg=$(head -n 1 "$awk_stderr" | tr -d '\r\n')
        case "$awk_err_msg" in
            *duplicate-key*)
                report_exit "refusal" "duplicate-key" "$(solstone_msg 260 "$awk_err_msg")"
                ;;
            *)
                report_exit "refusal" "schema-invalid" "$(solstone_msg 270 "$awk_err_msg")"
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
            solstone_msg 366
            solstone_msg 247 "$(cat "${manifest_dir}/components/journal/version" 2>/dev/null || echo "")"
            solstone_msg 136 "$(cat "${manifest_dir}/components/desktop/version" 2>/dev/null || echo "")"
            if [ "$catalogue_has_tmux" -eq 1 ]; then
                solstone_msg 436 "$(cat "${manifest_dir}/components/tmux/version" 2>/dev/null || echo "")"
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
                log_info "$(solstone_msg 288 "$notice_msg")"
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
                            report_exit "refusal" "desktop-aarch64" "$(solstone_msg 374 "$HOST_ARCH")"
                        fi
                        ;;
                    tmux)
                        if [ "$catalogue_has_tmux" -eq 0 ] && [ "$OPT_UPGRADE" -eq 0 ] && [ "$OPT_UNINSTALL" -eq 0 ]; then
                            report_exit "refusal" "invalid-selection" "$(solstone_msg 369)"
                        fi
                        ;;
                    *)
                        report_exit "refusal" "unknown-component" "$(solstone_msg 469 "$c")"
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
            [ -n "$SELECTED_COMPONENTS" ] || report_exit refusal missing-value "$(solstone_msg 277 "--components")"
            ;;
    esac
    fi

    case " $SELECTED_COMPONENTS " in
        *" journal "*|*" cli "*)
            if standalone_receipt_present && ! tree_receipt_records_journal; then
                if [ "$OPT_UNINSTALL" -eq 1 ]; then
                    report_exit refusal standalone-install "$(solstone_msg 388 "$STANDALONE_PREFIX" "--upgrade")"
                fi
                sel_role=journal
                case " $SELECTED_COMPONENTS " in *" cli "*) sel_role=cli ;; esac
                detect_standalone_journal "$sel_role"
            elif standalone_receipt_present && [ "${JOURNAL_PREFIX:-$OPT_PREFIX}" != "$STANDALONE_PREFIX" ] && [ "$OPT_PREFIX" != "$STANDALONE_PREFIX" ]; then
                report_exit refusal standalone-install "$(solstone_msg 414 "$STANDALONE_PREFIX" "https://github.com/solpbc/solstone/blob/main/INSTALL.md")"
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
            report_exit "refusal" "incomplete-variants" "$(solstone_msg 479 "${check_var}" "${comp}" "${HOST_ARCH}")"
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
            report_exit "refusal" "pin-mismatch" "$(solstone_msg 276 "verifier_id" "$actual_verifier_id" "$expected_verifier_id" "$comp")"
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
        report_exit "success" "dry-run-completed" "$(solstone_msg 326)"
    fi

    handle_tmux_move

    if [ -n "$PACKAGE_SELECTED_COMPONENTS" ]; then
        if [ "$TEST_SEAM" -eq 0 ]; then
            for package_tool in $(package_route_tools); do
                command -v "$package_tool" >/dev/null 2>&1 || report_exit refusal missing-package-tool "$(solstone_msg 319 "$package_tool")"
            done
            if [ "$(id -u)" -eq 0 ]; then
                for root_pkg_c in $PACKAGE_SELECTED_COMPONENTS; do
                    case "$root_pkg_c" in
                        journal|desktop|tmux)
                            [ "$(component_no_start "$root_pkg_c")" -eq 1 ] \
                                || report_exit refusal user-session-required "$(solstone_msg 339 "--no-start")"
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
