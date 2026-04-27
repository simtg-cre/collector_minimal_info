#!/bin/bash

# ─────────────────────────────────────────────────────────────
#  WhaTap Collector Server Minimal Info Script
#  Requires: bash 4+
# ─────────────────────────────────────────────────────────────

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m'

STATE_FILE="/tmp/.whatap_patch_state"

# ═══════════════════════════════════════════════════════════════
#  Command availability & fallbacks
# ═══════════════════════════════════════════════════════════════

HAS_RSYNC=0; HAS_BC=0; HAS_AWK=0; HAS_FREE=0
HAS_NPROC=0; HAS_DU=0; HAS_DF=0; HAS_STAT=0
HAS_READLINK=0; HAS_REALPATH=0; HAS_FIND=0; HAS_HOSTNAME_I=0
HAS_IP=0; HAS_GREP_P=0; HAS_DECLARE_A=0

check_cmds() {
    command -v rsync    &>/dev/null && HAS_RSYNC=1
    command -v bc       &>/dev/null && HAS_BC=1
    command -v awk      &>/dev/null && HAS_AWK=1
    command -v free     &>/dev/null && HAS_FREE=1
    command -v nproc    &>/dev/null && HAS_NPROC=1
    command -v du       &>/dev/null && HAS_DU=1
    command -v df       &>/dev/null && HAS_DF=1
    command -v find     &>/dev/null && HAS_FIND=1
    command -v ip       &>/dev/null && HAS_IP=1
    readlink -f / &>/dev/null       && HAS_READLINK=1
    command -v realpath &>/dev/null && HAS_REALPATH=1
    hostname -I         &>/dev/null && HAS_HOSTNAME_I=1
    echo "" | grep -oP 'x' &>/dev/null && HAS_GREP_P=1
    stat -c "%a" / &>/dev/null      && HAS_STAT=1
    # bash 4+ associative array check
    bash -c 'declare -A _t' 2>/dev/null && HAS_DECLARE_A=1
}

# ── Portable wrappers ─────────────────────────────────────────

# IP 주소
get_ip() {
    local ip=""
    [ $HAS_HOSTNAME_I -eq 1 ] && ip=$(hostname -I 2>/dev/null | awk '{print $1}')
    [ -z "$ip" ] && [ $HAS_IP -eq 1 ] && \
        ip=$(ip route get 1 2>/dev/null | awk '/src/{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}')
    [ -z "$ip" ] && [ $HAS_IP -eq 1 ] && \
        ip=$(ip addr 2>/dev/null | awk '/inet /{gsub(/\/.*/,"",$2); if($2!="127.0.0.1") {print $2; exit}}')
    echo "${ip:--}"
}

# 파일 권한
get_perm() {
    local path="$1"
    if [ $HAS_STAT -eq 1 ]; then
        stat -c "%a" "$path" 2>/dev/null
    else
        stat -f "%OLp" "$path" 2>/dev/null || \
        ls -ld "$path" 2>/dev/null | awk '{print $1}'
    fi
}

# 경로 resolve
resolve_path() {
    local p="$1"
    if [ $HAS_READLINK -eq 1 ]; then
        readlink -f "$p" 2>/dev/null && return
    fi
    if [ $HAS_REALPATH -eq 1 ]; then
        realpath "$p" 2>/dev/null && return
    fi
    echo "$p"
}

# 용량(bytes) 조회
get_bytes() {
    local path="$1"
    [ $HAS_DU -eq 1 ] || { echo 0; return; }
    du -sb "$path" 2>/dev/null | awk '{print $1}' || \
    du -sk "$path" 2>/dev/null | awk '{print $1*1024}'
}

# bytes → 읽기 좋은 단위 (awk 사용, bc 불필요)
fmt_bytes() {
    local b=${1:-0}
    if [ $HAS_AWK -eq 1 ]; then
        awk -v b="$b" 'BEGIN{
            if      (b>=1073741824) printf "%.1fG", b/1073741824
            else if (b>=1048576)    printf "%.1fM", b/1048576
            else if (b>=1024)       printf "%.1fK", b/1024
            else                    printf "%dB",   b
        }'
    else
        echo "${b}B"
    fi
}

# CPU 코어 수
get_cores() {
    [ $HAS_NPROC -eq 1 ] && nproc 2>/dev/null && return
    [ -f /proc/cpuinfo ] && grep -c ^processor /proc/cpuinfo 2>/dev/null && return
    echo "-"
}

# 메모리 정보
get_mem() {
    if [ $HAS_FREE -eq 1 ]; then
        MEM_TOTAL=$(free -h 2>/dev/null | awk '/^Mem:/{print $2}')
        MEM_USED=$(free -h  2>/dev/null | awk '/^Mem:/{print $3}')
        MEM_FREE=$(free -h  2>/dev/null | awk '/^Mem:/{print $4}')
    elif [ -f /proc/meminfo ]; then
        local total_kb used_kb free_kb
        total_kb=$(awk '/MemTotal/{print $2}'     /proc/meminfo)
        free_kb=$(awk  '/MemAvailable/{print $2}' /proc/meminfo)
        used_kb=$(( total_kb - free_kb ))
        MEM_TOTAL="${total_kb}K"
        MEM_USED="${used_kb}K"
        MEM_FREE="${free_kb}K"
    else
        MEM_TOTAL="-"; MEM_USED="-"; MEM_FREE="-"
    fi
}

# grep -oP fallback
grep_pct() {
    local line="$1"
    if [ $HAS_GREP_P -eq 1 ]; then
        echo "$line" | grep -oP '\d+(?=%)' | tail -1
    else
        echo "$line" | sed -n 's/.*[[:space:]]\([0-9]*\)%.*/\1/p' | tail -1
    fi
}

# ─────────────────────────────────────────────────────────────
#  State helpers
# ─────────────────────────────────────────────────────────────

save_state() {
    {
        echo "WHATAP_HOME=${WHATAP_HOME}"
        echo "OWNER=${OWNER}"
    } > "$STATE_FILE"
}

load_state() {
    [ -f "$STATE_FILE" ] && source "$STATE_FILE"
}


# ─────────────────────────────────────────────────────────────
#  UI helpers
# ─────────────────────────────────────────────────────────────

divider() {
    echo -e "  \033[2m────────────────────────────────────────────────────\033[0m"
}

# 1줄짜리 progress bar — 0% → 100%로 채워지며 완료된 라인은 그대로 유지
_progress_step() {
    local idx="$1" total="$2" label="$3"
    local bw=20 i pct filled empty bar

    if [ -t 1 ]; then
        for pct in 20 40 60 80 100; do
            filled=$((pct * bw / 100))
            empty=$((bw - filled))
            bar=""
            for ((i=0; i<filled; i++)); do bar+="█"; done
            for ((i=0; i<empty;  i++)); do bar+="░"; done
            if [ "$pct" -eq 100 ]; then
                printf "\r  ${GREEN}[%s]${NC} %3d%%  [%d/%d] %s\033[K" \
                    "$bar" "$pct" "$idx" "$total" "$label"
            else
                printf "\r  ${CYAN}[%s]${NC} %3d%%  [%d/%d] %s\033[K" \
                    "$bar" "$pct" "$idx" "$total" "$label"
            fi
            sleep 0.04 2>/dev/null
        done
        printf "\n"
    else
        bar=""
        for ((i=0; i<bw; i++)); do bar+="█"; done
        printf "  [%s] 100%%  [%d/%d] %s\n" "$bar" "$idx" "$total" "$label"
    fi
}

# ─────────────────────────────────────────────────────────────
#  Main menu
# ─────────────────────────────────────────────────────────────

main_menu() {
    while true; do
        clear
        load_state

        echo ""
        echo -e "${CYAN}╔════════════════════════════════════════════════╗${NC}"
        echo -e "${CYAN}║  WhaTap Collector Server Minimal Info Script   ║${NC}"
        echo -e "${CYAN}╠════════════════════════════════════════════════╣${NC}"
        echo -e "${CYAN}║                                                ║${NC}"
        echo -e "${CYAN}║${NC}      ${BOLD}▶  WhaTap Minimal Info Report${NC}             ${CYAN}║${NC}"
        echo -e "${CYAN}║                                                ║${NC}"
        echo -e "${CYAN}╚════════════════════════════════════════════════╝${NC}"
        echo ""

        # ── Detect arrow-key menu support ────────────────────
        local _can_arrow=0
        if [ -t 0 ] && [ -t 1 ] && command -v tput &>/dev/null \
            && [ -n "$TERM" ] && [ "$TERM" != "dumb" ]; then
            _can_arrow=1
        fi

        local _choice=0   # 0=Start, 1=Cancel

        if [ $_can_arrow -eq 1 ]; then
            # ── Arrow-key navigable menu ─────────────────────
            echo -e "  \033[2m↑ ↓ to select  ·  Enter to confirm  ·  q to cancel\033[0m"
            echo ""

            tput civis 2>/dev/null
            trap 'tput cnorm 2>/dev/null' EXIT

            local _drawn=0 _k _k2
            while true; do
                [ "$_drawn" -eq 1 ] && tput cuu 2 2>/dev/null

                if [ "$_choice" -eq 0 ]; then
                    echo -e "  ${BOLD}${GREEN}▶${NC} ${BOLD}Start${NC}\033[K"
                    echo -e "  \033[2m✕ Cancel\033[0m\033[K"
                else
                    echo -e "  \033[2m▶ Start\033[0m\033[K"
                    echo -e "  ${BOLD}${RED}✕${NC} ${BOLD}Cancel${NC}\033[K"
                fi
                _drawn=1

                IFS= read -rsn1 _k
                case "$_k" in
                    $'\x1b')
                        read -rsn2 -t 0.1 _k2 2>/dev/null
                        case "$_k2" in
                            '[A'|'[D') _choice=0 ;;
                            '[B'|'[C') _choice=1 ;;
                        esac
                        ;;
                    '')   break ;;
                    q|Q)  _choice=1; break ;;
                    k|K)  _choice=0 ;;
                    j|J)  _choice=1 ;;
                esac
            done

            tput cnorm 2>/dev/null
            trap - EXIT
            echo ""
        else
            # ── Fallback: Enter / any key ────────────────────
            echo -e "  ${GREEN}▶${NC} [Enter] Start"
            echo -en "  ${RED}✕${NC} [Any key] Cancel "
            local CHOICE
            read -r CHOICE
            echo ""
            [ -n "$CHOICE" ] && _choice=1
        fi

        if [ "$_choice" -eq 0 ]; then
            regular_maintenance
        else
            echo -e "  Cancelled."
            echo ""
            exit 0
        fi
    done
}


# ─────────────────────────────────────────────────────────────
#  License (used by WhaTap Minimal Info)
# ─────────────────────────────────────────────────────────────

_collect_license() {
    local WHATAP_HOME="$1"
    local LIC_FILE="${WHATAP_HOME}/license/whatap.license"
    local CONF_FILE="${WHATAP_HOME}/conf/account.conf"

    if [ -s "$LIC_FILE" ]; then
        echo "  WhaTap License : V4"
        echo ""
        echo "  File : $LIC_FILE"
        echo ""
        echo "  Contents:"
        echo "  ──────────────────────────────────────────────────"
        while IFS= read -r line; do
            echo "    $line"
        done < "$LIC_FILE"
    else
        echo "  WhaTap License : V1"
        echo ""
        if [ ! -f "$CONF_FILE" ]; then
            echo "  account.conf not found : $CONF_FILE"
            return 1
        fi
        local OWNER_VAL LIC_VAL
        OWNER_VAL=$(grep -E '^[[:space:]]*owner[[:space:]]*=' "$CONF_FILE" 2>/dev/null \
            | head -1 | sed 's/.*=[[:space:]]*//')
        LIC_VAL=$(grep -E '^[[:space:]]*license[[:space:]]*=' "$CONF_FILE" 2>/dev/null \
            | head -1 | sed 's/.*=[[:space:]]*//')
        echo "  File : $CONF_FILE"
        echo ""
        printf "    %-12s : %s\n" "owner"   "${OWNER_VAL:-(not found)}"
        printf "    %-12s : %s\n" "license" "${LIC_VAL:-(not found)}"
    fi
}

# ═══════════════════════════════════════════════════════════════
#  WhaTap Minimal Info
# ═══════════════════════════════════════════════════════════════

regular_maintenance() {
    # ── Pre-Patch Setup ──────────────────────────────────────
    clear
    echo ""
    echo -e "${CYAN}╔══════════════════════════╗${NC}"
    echo -e "${CYAN}║    WhaTap Minimal Info   ║${NC}"
    echo -e "${CYAN}╚══════════════════════════╝${NC}"
    step1 quiet
    echo ""
    load_state
    if [ -z "$WHATAP_HOME" ]; then
        echo -e "  ${RED}✗ Pre-Patch Setup failed. Aborting WhaTap Minimal Info.${NC}"
        echo ""
        read -rp "  Press Enter to return..."
        return 1
    fi

    # ── Collect all data once (with progress) ────────────────
    echo ""

    local RM_HEAP_PROCS
    RM_HEAP_PROCS=$(ps -ef 2>/dev/null | grep java | grep 'whatap.server' | grep -v grep)
    _progress_step 1 5 "Heap Memory Info"

    local YARD_DIR="${WHATAP_HOME}/yardbase"
    local RM_YARD_DIRS=() RM_YARD_SIZES=() RM_YARD_SIZES_KB=() RM_YARD_TOTAL="" RM_DISK_KB=0 RM_DISK_TOTAL_H="" RM_DISK_USED_PCT=""
    if [ -d "$YARD_DIR" ] && [ $HAS_DU -eq 1 ]; then
        if [ $HAS_DF -eq 1 ]; then
            RM_DISK_KB=$(df -k "$YARD_DIR" 2>/dev/null | awk 'NR==2{print $2}')
            RM_DISK_TOTAL_H=$(df -h "$YARD_DIR" 2>/dev/null | awk 'NR==2{print $2}')
            RM_DISK_USED_PCT=$(df -h "$YARD_DIR" 2>/dev/null | awk 'NR==2{print $5}')
        fi
        [ "${RM_DISK_KB:-0}" -le 0 ] && RM_DISK_KB=0
        while IFS=$'\t' read -r _ykb _ypath; do
            [ -d "$_ypath" ] || continue
            RM_YARD_DIRS+=("$_ypath")
            RM_YARD_SIZES+=("$(fmt_bytes $((_ykb * 1024)))")
            RM_YARD_SIZES_KB+=("$_ykb")
        done < <(du -sk "${YARD_DIR}"//* 2>/dev/null | sort -rn)
        RM_YARD_TOTAL=$(du -sh "$YARD_DIR" 2>/dev/null | awk '{print $1}')
    fi
    _progress_step 2 5 "Yardbase Directory Usage"

    local LOGS_DIR="${WHATAP_HOME}/logs"
    local RM_LOG_FILES=()
    if [ -d "$LOGS_DIR" ]; then
        while IFS= read -r _lfp; do
            [ -f "$_lfp" ] || continue
            local _bn; _bn=$(basename "$_lfp")
            [[ "$_bn" =~ \.[0-9]{8}$ ]] && continue
            [[ "$_bn" =~ [0-9]{8}\. ]] && continue
            RM_LOG_FILES+=("$_lfp")
        done < <(ls -1t "${LOGS_DIR}"/* 2>/dev/null)
    fi
    _progress_step 3 5 "Log Files Check"

    local RM_JAVA_BIN RM_JAVA_VER RM_JAVA_PATH
    RM_JAVA_BIN=$(ps -ef 2>/dev/null | grep java | grep 'whatap.server' | grep -v grep | awk '{print $8}' | head -1)
    [ -z "$RM_JAVA_BIN" ] && RM_JAVA_BIN=$(command -v java 2>/dev/null)
    if [ -n "$RM_JAVA_BIN" ]; then
        RM_JAVA_VER=$("$RM_JAVA_BIN" -version 2>&1 | head -1)
        RM_JAVA_PATH=$(resolve_path "$RM_JAVA_BIN")
    fi

    local RM_WT_MOUNT RM_WT_USED_PCT RM_WT_USED RM_WT_AVAIL RM_WT_TOTAL
    if [ $HAS_DF -eq 1 ] && [ -n "$WHATAP_HOME" ] && [ -d "$WHATAP_HOME" ]; then
        RM_WT_MOUNT=$(df   "$WHATAP_HOME" 2>/dev/null | awk 'NR==2{print $6}')
        RM_WT_USED_PCT=$(df "$WHATAP_HOME" 2>/dev/null | awk 'NR==2{print $5}')
        RM_WT_USED=$(df -h  "$WHATAP_HOME" 2>/dev/null | awk 'NR==2{print $3}')
        RM_WT_AVAIL=$(df -h "$WHATAP_HOME" 2>/dev/null | awk 'NR==2{print $4}')
        RM_WT_TOTAL=$(df -h "$WHATAP_HOME" 2>/dev/null | awk 'NR==2{print $2}')
    fi

    local RM_RPT_DATE; RM_RPT_DATE=$(date "+%Y-%m-%d %H:%M:%S")
    local RM_SERVER_IP; RM_SERVER_IP=$(get_ip)

    # ── System info ──────────────────────────────────────────
    local RM_HOSTNAME; RM_HOSTNAME=$(hostname 2>/dev/null)
    [ -z "$RM_HOSTNAME" ] && RM_HOSTNAME="-"

    local RM_OS_INFO RM_KERNEL RM_OS_FULL
    RM_OS_INFO=$(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"')
    [ -z "$RM_OS_INFO" ] && RM_OS_INFO=$(uname -sr 2>/dev/null || echo "-")
    RM_KERNEL=$(uname -r 2>/dev/null || echo "-")
    RM_OS_FULL=$(echo "${RM_OS_INFO} (kernel: ${RM_KERNEL})" | cut -c1-49)

    local RM_UPTIME
    RM_UPTIME=$(uptime -p 2>/dev/null | sed 's/^up //')
    [ -z "$RM_UPTIME" ] && RM_UPTIME=$(uptime 2>/dev/null | awk -F'up ' '{print $2}' | awk -F',  *load' '{print $1}')
    [ -z "$RM_UPTIME" ] && RM_UPTIME="-"
    RM_UPTIME=$(echo "$RM_UPTIME" | cut -c1-49)

    local RM_CPU_CORES; RM_CPU_CORES=$(get_cores)

    get_mem
    local RM_MEM_STR="-"
    if [ -n "$MEM_USED" ] && [ -n "$MEM_TOTAL" ] && [ "$MEM_USED" != "-" ]; then
        RM_MEM_STR="${MEM_USED} / ${MEM_TOTAL}"
        [ -n "$MEM_FREE" ] && [ "$MEM_FREE" != "-" ] && \
            RM_MEM_STR="${RM_MEM_STR}  (free ${MEM_FREE})"
    fi
    RM_MEM_STR=$(echo "$RM_MEM_STR" | cut -c1-49)
    _progress_step 4 5 "System Info"

    # ── Generate report into variable (display + save) ───────
    local _RM_REPORT
    _RM_REPORT=$({
    # ── Report Header ────────────────────────────────────────
    echo ""
    echo -e "${CYAN}  ╔══════════════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${CYAN}  ║  WhaTap Minimal Info Report                                          ║${NC}"
    echo -e "${CYAN}  ╠══════════════════════════════════════════════════════════════════════╣${NC}"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Date"         "$RM_RPT_DATE"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Hostname"     "$RM_HOSTNAME"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Server IP"    "$RM_SERVER_IP"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "OS"           "$RM_OS_FULL"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Uptime"       "$RM_UPTIME"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "CPU Cores"    "$RM_CPU_CORES"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Memory"       "$RM_MEM_STR"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Server Path"  "${WHATAP_HOME:--}"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Owner"        "${OWNER:--}"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Java Version" "${RM_JAVA_VER:-(not found)}"
    printf  "  ${CYAN}║${NC}  ${BOLD}%-16s${NC}: %-49s${CYAN}║${NC}\n" "Java Path"    "${RM_JAVA_PATH:-(not found)}"
    echo -e "${CYAN}  ╚══════════════════════════════════════════════════════════════════════╝${NC}"

    # ── [1/5] Disk Info ──────────────────────────────────────
    echo ""
    echo -e "${CYAN}  ┌─────────────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${CYAN}  │  [1/5]  Disk Info                                                   │${NC}"
    echo -e "${CYAN}  └─────────────────────────────────────────────────────────────────────┘${NC}"
    echo ""
    if [ $HAS_DF -eq 0 ]; then
        echo -e "  \033[2m  df not available\033[0m"
    else
        printf "  \033[1m%-22s %6s %6s %6s %5s  %s\033[0m\n" "Filesystem" "Size" "Used" "Avail" "Use%" "Mount"
        echo -e "  \033[2m──────────────────────────────────────────────────────────────────────\033[0m"
        df -h 2>/dev/null | awk -v wt="${RM_WT_MOUNT}" '
            /^\// {
                mark = ($6 == wt) ? "  \033[1;33m<-- WhaTap\033[0m" : ""
                printf "  %-22s %6s %6s %6s \033[0;36m%5s\033[0m  %-22s%s\n", $1,$2,$3,$4,$5,$6,mark
            }'
        echo ""
        if [ -n "$RM_WT_MOUNT" ]; then
            printf "  \033[1m%-16s\033[0m : ${CYAN}%s${NC}\n" "WhaTap mount"  "$RM_WT_MOUNT"
            printf "  \033[1m%-16s\033[0m : ${CYAN}%s${NC}  (used %s / total %s, avail %s)\n" \
                "Disk usage" "$RM_WT_USED_PCT" "$RM_WT_USED" "$RM_WT_TOTAL" "$RM_WT_AVAIL"
        else
            echo -e "  \033[2m  WhaTap mount point not found\033[0m"
        fi
    fi

    # ── [2/5] Heap Memory Info ───────────────────────────────
    echo ""
    echo -e "${CYAN}  ┌─────────────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${CYAN}  │  [2/5]  Heap Memory Info                                            │${NC}"
    echo -e "${CYAN}  └─────────────────────────────────────────────────────────────────────┘${NC}"
    echo ""
    if [ -z "$RM_HEAP_PROCS" ]; then
        echo -e "  \033[2m  No whatap.server process found.\033[0m"
    else
        printf "  \033[1m%-6s  %-50s  %8s  %8s\033[0m\n" "PID" "Module" "-Xms" "-Xmx"
        echo -e "  \033[2m────────────────────────────────────────────────────────────────────────\033[0m"
        while IFS= read -r proc; do
            [ -z "$proc" ] && continue
            local _jp _xms _xmx _jn _pid
            _pid=$(echo "$proc" | awk '{print $2}')
            _jp=$(echo "$proc" | grep -o '[^ ]*whatap\.server[^ ]*\.jar' | head -1)
            [ -z "$_jp" ] && continue
            _jn=$(basename "$_jp")
            _xms=$(echo "$proc" | grep -o '\-Xms[^ ]*' | head -1 | sed 's/-Xms//')
            _xmx=$(echo "$proc" | grep -o '\-Xmx[^ ]*' | head -1 | sed 's/-Xmx//')
            printf "  %-6s  %-50s  %8s  %8s\n" "$_pid" "$_jn" "${_xms:--}" "${_xmx:--}"
        done <<< "$RM_HEAP_PROCS"
    fi

    # ── [3/5] Yardbase Directory Usage ───────────────────────
    echo ""
    echo -e "${CYAN}  ┌─────────────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${CYAN}  │  [3/5]  Yardbase Directory Usage                                    │${NC}"
    echo -e "${CYAN}  └─────────────────────────────────────────────────────────────────────┘${NC}"
    echo ""
    if [ ! -d "$YARD_DIR" ]; then
        echo -e "  \033[2m  yardbase not found : ${YARD_DIR}\033[0m"
    elif [ "${#RM_YARD_DIRS[@]}" -eq 0 ]; then
        echo -e "  \033[2m  (no subdirectories found)\033[0m"
    else
        printf "  \033[1m%-4s  %-10s  %7s  %s\033[0m\n" "No." "Size" "Disk%" "Directory"
        echo -e "  \033[2m──────────────────────────────────────────────────────\033[0m"
        local _yi
        for _yi in "${!RM_YARD_DIRS[@]}"; do
            local _ypct="-"
            if [ "${RM_DISK_KB:-0}" -gt 0 ] && [ $HAS_AWK -eq 1 ]; then
                _ypct=$(awk -v k="${RM_YARD_SIZES_KB[$_yi]}" -v d="$RM_DISK_KB" \
                    'BEGIN{printf "%.1f%%", k/d*100}')
            fi
            printf "  %-4s  %-10s  ${CYAN}%7s${NC}  %s\n" \
                "$((_yi+1))" "${RM_YARD_SIZES[$_yi]}" "$_ypct" "$(basename "${RM_YARD_DIRS[$_yi]}")"
        done
        echo ""
        local _rm_disk_info=""
        if [ -n "$RM_DISK_TOTAL_H" ] && [ -n "$RM_DISK_USED_PCT" ]; then
            _rm_disk_info="  \033[2m(Disk ${RM_DISK_TOTAL_H} total, ${CYAN}${RM_DISK_USED_PCT}${NC}\033[2m used)\033[0m"
        elif [ -n "$RM_DISK_TOTAL_H" ]; then
            _rm_disk_info="  \033[2m(Disk ${RM_DISK_TOTAL_H} total)\033[0m"
        fi
        echo -e "  Total : ${CYAN}${RM_YARD_TOTAL}${NC}  (${YARD_DIR})${_rm_disk_info}"
    fi

    # ── [4/5] Log Files Check ────────────────────────────────
    echo ""
    echo -e "${CYAN}  ┌─────────────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${CYAN}  │  [4/5]  Log Files Check                                             │${NC}"
    echo -e "${CYAN}  └─────────────────────────────────────────────────────────────────────┘${NC}"
    echo ""
    if [ ! -d "$LOGS_DIR" ]; then
        echo -e "  \033[2m  logs directory not found : ${LOGS_DIR}\033[0m"
    elif [ "${#RM_LOG_FILES[@]}" -eq 0 ]; then
        echo -e "  \033[2m  (no log files)\033[0m"
    else
        local _lperm _lowner
        _lperm=$(get_perm "$LOGS_DIR")
        _lowner=$(ls -ld "$LOGS_DIR" 2>/dev/null | awk '{print $3":"$4}')
        echo -e "  \033[2mPath: ${LOGS_DIR}   Owner: ${_lowner}   Permission: ${_lperm}\033[0m"
        echo ""
        printf "  \033[1m%-4s  %-28s  %-10s  %-10s  %8s  %s\033[0m\n" \
            "No." "File" "Owner" "Group" "Size" "Last Modified"
        echo -e "  \033[2m──────────────────────────────────────────────────────────────────────────\033[0m"
        local _li
        for _li in "${!RM_LOG_FILES[@]}"; do
            local _lfp="${RM_LOG_FILES[$_li]}"
            local _lf _lsz _lo _lg _ld
            _lf=$(basename "$_lfp")
            _lsz=$(du -sh "$_lfp" 2>/dev/null | awk '{print $1}')
            _lo=$(ls -l "$_lfp" 2>/dev/null | awk '{print $3}')
            _lg=$(ls -l "$_lfp" 2>/dev/null | awk '{print $4}')
            _ld=$(ls -l --time-style="+%Y-%m-%d %H:%M" "$_lfp" 2>/dev/null | awk '{print $6,$7}')
            [ -z "$_ld" ] && _ld=$(ls -l "$_lfp" 2>/dev/null | awk '{print $6,$7,$8}')
            printf "  %-4s  %-28s  %-10s  %-10s  %8s  %s\n" \
                "$((_li+1))" "$_lf" "${_lo:--}" "${_lg:--}" "${_lsz:--}" "${_ld:--}"
        done
    fi

    # ── [5/5] License Check ──────────────────────────────────
    echo ""
    echo -e "${CYAN}  ┌─────────────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${CYAN}  │  [5/5]  License Check                                               │${NC}"
    echo -e "${CYAN}  └─────────────────────────────────────────────────────────────────────┘${NC}"
    echo ""
    _collect_license "$WHATAP_HOME"
    echo ""
    })
    _progress_step 5 5 "Generating Report"

    # ── Display report on screen ─────────────────────────────
    echo "$_RM_REPORT"

    # ── Save report to file (ANSI stripped) ──────────────────
    local _RM_TODAY; _RM_TODAY=$(date +%Y%m%d 2>/dev/null || echo "00000000")
    local _RM_NOW;   _RM_NOW=$(date +%H%M%S 2>/dev/null || echo "000000")
    local _RM_SAFE_IP; _RM_SAFE_IP=$(echo "$RM_SERVER_IP" | sed 's/[^0-9.]//g')
    [ -z "$_RM_SAFE_IP" ] && _RM_SAFE_IP="server"
    local _RM_DEFAULT_NAME="${_RM_SAFE_IP}_WhaTap_minimal_info_${_RM_TODAY}_${_RM_NOW}.txt"

    echo ""
    divider
    echo ""
    echo -e "  \033[2mDefault: ${_RM_DEFAULT_NAME}\033[0m"
    read -rp "  Output filename (Enter for default  ·  'q' to cancel) : " _RM_INPUT_NAME
    echo ""

    case "$_RM_INPUT_NAME" in
        q|Q) return 0 ;;
    esac

    [ -z "$_RM_INPUT_NAME" ] && _RM_INPUT_NAME="$_RM_DEFAULT_NAME"

    local _RM_SAVEFILE
    case "$_RM_INPUT_NAME" in
        /*) _RM_SAVEFILE="$_RM_INPUT_NAME" ;;
        *)  _RM_SAVEFILE="$(pwd)/${_RM_INPUT_NAME}" ;;
    esac
    echo "$_RM_REPORT" | sed 's/\x1b\[[0-9;]*m//g' > "$_RM_SAVEFILE" 2>/dev/null

    echo ""
    divider
    echo ""
    if [ -s "$_RM_SAVEFILE" ]; then
        echo -e "  ${GREEN}✓ Report saved${NC}"
        echo -e "    ${CYAN}${_RM_SAVEFILE}${NC}"
    else
        echo -e "  ${RED}✗ Failed to save report : ${_RM_SAVEFILE}${NC}"
    fi
    echo ""
    echo -e "  ${CYAN}1)${NC}  Move to that folder"
    echo -e "  ${CYAN}2)${NC}  Back"
    echo ""
    read -rp "  Select [1 / 2] : " _RM_NEXT
    echo ""

    case "$_RM_NEXT" in
        1)
            local _RM_SAVEDIR; _RM_SAVEDIR=$(dirname "$_RM_SAVEFILE")
            if [ -d "$_RM_SAVEDIR" ]; then
                echo -e "  ${GREEN}✓ Spawning shell in:${NC} ${_RM_SAVEDIR}"
                echo -e "  \033[2m  Type 'exit' to return to the script.\033[0m"
                echo ""
                ( cd "$_RM_SAVEDIR" && exec "${SHELL:-bash}" )
            else
                echo -e "  ${RED}✗ Folder not found : ${_RM_SAVEDIR}${NC}"
                echo ""
                read -rp "  Press Enter to return..."
            fi
            ;;
        *)
            ;;
    esac
    echo ""

    return 0
}

# ═══════════════════════════════════════════════════════════════
#  Step 1. Pre-Patch Setup
# ═══════════════════════════════════════════════════════════════

step1() {
    local _Q="${1:-}"

    [ "$_Q" != "quiet" ] && {
        echo -e "${CYAN}╔══════════════════════════════════════════════════════════╗${NC}"
        echo -e "${CYAN}║             Pre-Patch Setup                              ║${NC}"
        echo -e "${CYAN}╚══════════════════════════════════════════════════════════╝${NC}"
        echo ""
    }

    # ──────────────────────────────────────────────
    # [1/2] 프로세스 탐지
    # ──────────────────────────────────────────────
    [ "$_Q" != "quiet" ] && {
        echo -e "  ${YELLOW}▌ [1/2]${NC}  Searching for whatap.server process ..."
        echo -e "  \033[2m  ───────────────────────────────────────────────────────\033[0m"
        echo ""
    }

    local RAW_PATHS
    RAW_PATHS=$(ps -ef 2>/dev/null | grep java | grep 'whatap.server' | \
        grep -v grep | grep -o '[^ ]*lib[^ ]*' | sort -u)

    if [ -z "$RAW_PATHS" ]; then
        echo -e "  ${RED}  ✗  whatap.server process not found.${NC}"
        echo -e "  \033[2m     Make sure the collector server is running.\033[0m"
        echo ""
        read -rp "  Enter server path manually (or press Enter to abort) : " WHATAP_HOME
        echo ""
        if [ -z "$WHATAP_HOME" ]; then
            echo -e "  ${RED}✗ Step aborted.${NC}"; return 1
        fi
    else
        [ "$_Q" != "quiet" ] && echo -e "  ${GREEN}  ✓  whatap.server process detected${NC}"
        [ "$_Q" != "quiet" ] && echo ""

        local HOME_PATH JAR
        local IDX=0
        local DETECTED_HOMES=()

        if [ $HAS_DECLARE_A -eq 1 ]; then
            declare -A GROUP_JARS
            declare -a GROUP_ORDER
            while IFS= read -r p; do
                HOME_PATH=$(echo "$p" | sed 's|/lib.*||')
                JAR=$(basename "$p")
                if [ -z "${GROUP_JARS[$HOME_PATH]+x}" ]; then
                    GROUP_ORDER+=("$HOME_PATH")
                    GROUP_JARS[$HOME_PATH]="$JAR"
                else
                    GROUP_JARS[$HOME_PATH]+=" $JAR"
                fi
            done <<< "$RAW_PATHS"

            for HOME_PATH in "${GROUP_ORDER[@]}"; do
                IDX=$((IDX + 1))
                DETECTED_HOMES+=("$HOME_PATH")
            done

            # Show path list: always in verbose mode, or when multiple paths need selection
            if [ "$_Q" != "quiet" ] || [ "$IDX" -gt 1 ]; then
                local _di=0
                for HOME_PATH in "${GROUP_ORDER[@]}"; do
                    _di=$((_di + 1))
                    echo -e "  ${CYAN}    ${_di})  ${HOME_PATH}${NC}"
                    for JAR in ${GROUP_JARS[$HOME_PATH]}; do
                        echo -e "         \033[2m·  ${JAR}\033[0m"
                    done
                    echo ""
                done
            fi
            unset GROUP_JARS GROUP_ORDER
        else
            local SEEN_HOMES=""
            while IFS= read -r p; do
                HOME_PATH=$(echo "$p" | sed 's|/lib.*||')
                echo "$SEEN_HOMES" | grep -qF "$HOME_PATH" && continue
                SEEN_HOMES="${SEEN_HOMES} ${HOME_PATH}"
                IDX=$((IDX + 1))
                DETECTED_HOMES+=("$HOME_PATH")
            done <<< "$RAW_PATHS"

            if [ "$_Q" != "quiet" ] || [ "$IDX" -gt 1 ]; then
                local _di
                for _di in "${!DETECTED_HOMES[@]}"; do
                    echo -e "  ${CYAN}    $((_di+1)))  ${DETECTED_HOMES[$_di]}${NC}"
                    echo ""
                done
            fi
        fi

        if [ "$IDX" -eq 1 ]; then
            WHATAP_HOME="${DETECTED_HOMES[0]}"
        else
            read -rp "  Multiple paths found. Select number [1-${IDX}] : " SEL
            echo ""
            if [[ "$SEL" =~ ^[0-9]+$ ]] && [ "$SEL" -ge 1 ] && [ "$SEL" -le "$IDX" ]; then
                WHATAP_HOME="${DETECTED_HOMES[$((SEL - 1))]}"
            else
                echo -e "  ${RED}✗ Invalid selection. Step aborted.${NC}"
                return 1
            fi
        fi
    fi

    if [ ! -d "$WHATAP_HOME" ]; then
        echo -e "  ${RED}✗ Path does not exist : ${WHATAP_HOME}${NC}"
        return 1
    fi

    [ "$_Q" != "quiet" ] && echo -e "  ${GREEN}  ✔  Server Path  →  ${WHATAP_HOME}${NC}"
    [ "$_Q" != "quiet" ] && echo ""

    # ──────────────────────────────────────────────
    # [2/2] 소유자 확인
    # ──────────────────────────────────────────────
    [ "$_Q" != "quiet" ] && {
        echo -e "  ${YELLOW}▌ [2/2]${NC}  Detecting file owner ..."
        echo -e "  \033[2m  ───────────────────────────────────────────────────────\033[0m"
        echo ""
    }
    OWNER=$(ls -ld "$WHATAP_HOME" 2>/dev/null | awk '{print $3":"$4}')
    [ "$_Q" != "quiet" ] && echo -e "  ${GREEN}  ✔  Owner        →  ${OWNER}${NC}"
    [ "$_Q" != "quiet" ] && echo ""

    save_state

    [ "$_Q" != "quiet" ] && {
        echo -e "  \033[2m  ───────────────────────────────────────────────────────\033[0m"
        echo -e "  ${GREEN}  ✓  Pre-Patch Setup complete${NC}"
        echo -e "  \033[2m  ───────────────────────────────────────────────────────\033[0m"
        echo ""
        printf "      ${BOLD}%-14s${NC}  %s\n" "Server Path" "$WHATAP_HOME"
        printf "      ${BOLD}%-14s${NC}  %s\n" "Owner"       "$OWNER"
        echo ""
    }
    return 0
}


# ─────────────────────────────────────────────────────────────
#  Entry point
# ─────────────────────────────────────────────────────────────

check_cmds
main_menu