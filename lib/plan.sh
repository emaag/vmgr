#!/usr/bin/env bash
#
# Video Manager Ultimate - Offline Plan Module
#
# For a drive that keeps dropping (a NAS): `catalog` records what is on the
# drive while it is connected; the *-plan commands then work out a rename,
# flatten or music reorganization from the catalog alone and write a plan file;
# plan-apply carries the plan out whenever the drive is back. plan-apply is
# resumable: moves that already happened are recognized and skipped, and a
# drive that disappears mid-run stops it cleanly.
#
# Plan file: "# key: value" header lines, then one "source<TAB>destination"
# line per move, both relative to the source-root and dest-root in the header.
#
# Dependencies: core.sh, logging.sh, utils.sh, file-ops.sh (rename transforms),
#               catalog.sh (the catalog files), jq
# Module: plan.sh
#

# Is the drive behind a folder reachable? A dropped network mount can hang a
# listing in the kernel where even `timeout` cannot stop it, so the check runs in the
# background and is abandoned after $2 seconds (default 15): the folder then counts
# as offline. Reachable means it exists and has at least one entry.
_plan_drive_online() {
    local dir="$1" max="${2:-15}" out waited=0 pid
    [[ -d "$dir" ]] 2>/dev/null || return 1
    out="$(mktemp)" || return 1
    ( ${PLAN_LISTER:-_plan_list_one} "$dir" > "$out" 2>/dev/null ) &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        if (( waited >= max * 10 )); then rm -f "$out"; return 1; fi   # stuck: leave it behind
        sleep 0.1; waited=$(( waited + 1 ))
    done
    [[ -s "$out" ]]; local rc=$?
    rm -f "$out"
    return $rc
}

# One entry of a folder, without listing the rest (a big folder over a network share
# takes minutes to list in full).
_plan_list_one() { find "$1" -mindepth 1 -maxdepth 1 -print -quit; }

# Find the cataloged drive and folder prefix for a path, even when the path is
# not reachable. Sets PLAN_DRIVE_ID, PLAN_MOUNT and PLAN_PREFIX ("" or "a/b/").
_plan_resolve_catalog_path() {
    local path="${1%/}" best="" id mp
    while IFS=$'\t' read -r id mp; do
        mp="${mp%/}"
        if [[ "$path" == "$mp" || "$path" == "$mp"/* || -z "$mp" ]]; then
            (( ${#mp} >= ${#best} )) && { best="$mp"; PLAN_DRIVE_ID="$id"; PLAN_MOUNT="$mp"; }
        fi
    done < <(jq -r '.drives[] | [.drive_id, .mount_point] | @tsv' "$CATALOG_DRIVES_DB" 2>/dev/null)
    [[ -n "$PLAN_DRIVE_ID" ]] || return 1
    local rest="${path#"$PLAN_MOUNT"}"; rest="${rest#/}"
    PLAN_PREFIX="${rest:+$rest/}"
}

# Load the catalog's records for the resolved drive into PLAN_KNOWN (full path ->
# size) and print "relpath<US>media_type<US>size" rows for the ones under the
# prefix. Args: none (uses PLAN_DRIVE_ID, PLAN_MOUNT, PLAN_PREFIX).
_plan_video_rows() {
    jq -r --arg d "$PLAN_DRIVE_ID" '
        select(.drive_id == $d)
        | [.relative_path, .media_type, (.file_size | tostring)] | join("\u001f")' \
        <(grep '^{"video_id"' "$CATALOG_DB" | sed 's/,$//')
}

# Shared start of a video plan: resolve the path, load every cataloged file of the
# drive into PLAN_KNOWN and the videos under the folder into PLAN_VIDEOS.
_plan_video_load() {
    local directory="${1%/}" rel mtype size
    command -v jq >/dev/null 2>&1 || { log_error "jq is needed for planning"; return 1; }
    [[ -f "${CATALOG_DB:-}" && -f "${CATALOG_DRIVES_DB:-}" ]] || { log_error "No catalog yet: run  catalog <folder>  while the drive is connected"; return 1; }
    PLAN_DRIVE_ID=""; PLAN_MOUNT=""; PLAN_PREFIX=""
    _plan_resolve_catalog_path "$directory" || { log_error "No cataloged drive holds: $directory (catalog it first)"; return 1; }
    PLAN_ROOT="$PLAN_MOUNT/${PLAN_PREFIX%/}"; PLAN_ROOT="${PLAN_ROOT%/}"
    declare -gA PLAN_KNOWN=()
    declare -ga PLAN_VIDEOS=()
    while IFS=$'\x1f' read -r rel mtype size; do
        PLAN_KNOWN["$PLAN_MOUNT/$rel"]="$size"
        [[ "$mtype" == video && "$rel" == "$PLAN_PREFIX"* ]] && PLAN_VIDEOS+=("$PLAN_MOUNT/$rel")
    done < <(_plan_video_rows)
    return 0
}

# A name that is not in PLAN_KNOWN or PLAN_TAKEN: "name (2).ext", "name (3).ext" ...
_plan_unique() {
    local dir="$1" name="$2" stem ext n=1 cand
    stem="${name%.*}"; ext=""; [[ "$name" == *.* ]] && ext=".${name##*.}"
    cand="$dir/$name"
    while [[ -n "${PLAN_KNOWN[$cand]+x}" || -n "${PLAN_TAKEN[$cand]+x}" ]]; do
        cand="$dir/$stem ($((++n)))$ext"
    done
    printf '%s' "$cand"
}

_plan_write() {
    local planfile="$1" type="$2" cleanup="$3"; shift 3
    mkdir -p -- "$(dirname "$planfile")" 2>/dev/null
    {
        echo "# vmgr $type plan"
        echo "# created: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "# source-root: $PLAN_ROOT"
        echo "# dest-root: $PLAN_ROOT"
        echo "# type: $type"
        echo "# cleanup-empty: $cleanup"
        echo "# format: source<TAB>destination (both relative to their root)"
        local line
        for line in "$@"; do printf '%s\n' "$line"; done
    } > "$planfile"
    echo ""
    echo -e "Plan written to: ${COLOR_BOLD}$planfile${COLOR_RESET} ($# moves)"
    echo "Review it, then run   plan-apply $planfile   when the drive is connected."
}

# Plan the video rename (current --pattern and options) for the videos directly
# in a folder, from the catalog.
# Args: $1 - folder, $2 - plan file
plan_video_rename() {
    local directory="$1" planfile="$2"
    local transform_fn
    if ! transform_fn=$(rename_transform_for_pattern "${RENAME_PATTERN:-bracket}"); then
        log_error "Unknown rename pattern: $RENAME_PATTERN (choose from: $RENAME_PATTERNS)"; return 1
    fi
    if [[ "${NORMALIZE_DATES:-false}" == true || "${TIDY_NAMES:-false}" == true ]]; then
        _RENAME_BASE_FN="$transform_fn"; transform_fn="_pattern_then_extras"
        [[ "${TIDY_NAMES:-false}" == true ]] && load_studio_aliases
    fi
    _plan_video_load "$directory" || return 1
    declare -gA PLAN_TAKEN=()
    local -a lines=()
    local f rest name new target dir
    for f in "${PLAN_VIDEOS[@]}"; do
        rest="${f#"$PLAN_ROOT"/}"
        [[ "$rest" != */* && "${rest}" != .* ]] || continue       # this folder only, like rename
        name="$rest"; new="$("$transform_fn" "$name")"
        [[ "$new" != "$name" && -n "$new" ]] || continue
        target="$PLAN_ROOT/$new"
        if [[ -n "${PLAN_KNOWN[$target]+x}" || -n "${PLAN_TAKEN[$target]+x}" ]]; then
            target="$(_plan_unique "$PLAN_ROOT" "$new")"
        fi
        PLAN_TAKEN["$target"]=1
        lines+=("$name"$'\t'"${target#"$PLAN_ROOT"/}")
    done
    echo -e "${COLOR_BOLD}${#PLAN_VIDEOS[@]} videos in the catalog, ${#lines[@]} to rename${COLOR_RESET}"
    local i; for (( i = 0; i < ${#lines[@]} && i < 25; i++ )); do printf '  %s\n      -> %s\n' "${lines[$i]%%$'\t'*}" "${lines[$i]#*$'\t'}"; done
    (( ${#lines[@]} > 25 )) && echo "  ... and $(( ${#lines[@]} - 25 )) more (all are in the plan file)"
    _plan_write "$planfile" "rename" no "${lines[@]}"
}

# Plan flattening: every video below the folder moves up into it. A file whose
# name is taken by one of the same size is left alone (a likely duplicate); any
# other clash gets "(2)".
plan_video_flatten() {
    local directory="$1" planfile="$2"
    _plan_video_load "$directory" || return 1
    declare -gA PLAN_TAKEN=()
    local -a lines=()
    local f rest base target skipped=0
    for f in "${PLAN_VIDEOS[@]}"; do
        rest="${f#"$PLAN_ROOT"/}"
        [[ "$rest" == */* ]] || continue
        base="${rest##*/}"; target="$PLAN_ROOT/$base"
        if [[ -n "${PLAN_KNOWN[$target]+x}" ]]; then
            if [[ "${PLAN_KNOWN[$target]}" == "${PLAN_KNOWN[$f]}" ]]; then skipped=$(( skipped + 1 )); continue; fi
            target="$(_plan_unique "$PLAN_ROOT" "$base")"
        elif [[ -n "${PLAN_TAKEN[$target]+x}" ]]; then
            target="$(_plan_unique "$PLAN_ROOT" "$base")"
        fi
        PLAN_TAKEN["$target"]=1
        lines+=("$rest"$'\t'"${target#"$PLAN_ROOT"/}")
    done
    echo -e "${COLOR_BOLD}${#lines[@]} videos to move up, ${skipped} skipped as likely duplicates${COLOR_RESET}"
    local i; for (( i = 0; i < ${#lines[@]} && i < 25; i++ )); do printf '  %s\n      -> %s\n' "${lines[$i]%%$'\t'*}" "${lines[$i]#*$'\t'}"; done
    (( ${#lines[@]} > 25 )) && echo "  ... and $(( ${#lines[@]} - 25 )) more (all are in the plan file)"
    _plan_write "$planfile" "flatten" no "${lines[@]}"
}

# Carry out a plan. Resumable: a move whose source is gone and whose target
# exists counts as done; if the drive drops partway the run stops and says how
# many remain; run it again to continue.
# Args: $1 - plan file, $2 - source root override (optional), $3 - dest root override (optional)
# Returns: 0 every move is done, 1 a move failed (worth retrying), 2 drive offline or
# dropped, 3 a move is impossible as planned (target name taken, or the file is gone)
plan_apply() {
    local planfile="$1" root="${2:-}" dest_root="${3:-}"
    [[ -f "$planfile" ]] || { log_error "Plan file not found: $planfile"; return 1; }
    [[ -n "$root" ]] || root="$(sed -n 's/^# source-root: //p' "$planfile" | head -n 1)"
    # --music-dest only redirects music plans, never video renames or flattening
    if [[ -z "$dest_root" && -n "${MUSIC_DEST:-}" ]] && grep -q '^# type: music$' "$planfile"; then
        dest_root="$MUSIC_DEST"
    fi
    [[ -n "$dest_root" ]] || dest_root="$(sed -n 's/^# dest-root: //p' "$planfile" | head -n 1)"
    root="${root%/}"; dest_root="${dest_root%/}"
    if ! _plan_drive_online "$root"; then
        log_error "The drive is not connected (or $root is empty or not answering). Reconnect it and run this again."
        return 2
    fi
    mkdir -p -- "$dest_root" 2>/dev/null || { log_error "Cannot reach: $dest_root"; return 2; }

    local total; total=$(grep -vc '^#' "$planfile")
    log_info "Applying $total planned move(s): $root -> $dest_root"
    local src dst moved=0 done_already=0 missing=0 conflict=0 failed=0 left=0 dropped=false cur=0
    local -A sdirs=()
    local videos=false sub_dir="" vsrc
    grep -qE '^# type: (rename|flatten)$' "$planfile" && videos=true
    while IFS=$'\t' read -r src dst; do
        [[ -n "$src" && "$src" != \#* ]] || continue
        cur=$(( cur + 1 ))
        if [[ "$dropped" == true ]]; then left=$(( left + 1 )); continue; fi
        # the drive going away mid-run shows as the root disappearing
        if [[ ! -d "$root" ]]; then dropped=true; left=$(( left + 1 )); continue; fi
        if [[ ! -e "$root/$src" ]]; then
            if [[ -e "$dest_root/$dst" ]]; then done_already=$(( done_already + 1 )); else missing=$(( missing + 1 )); fi
            continue
        fi
        if [[ -e "$dest_root/$dst" ]]; then conflict=$(( conflict + 1 )); continue; fi
        if [[ "$DRY_RUN" == true ]]; then
            echo -e "${COLOR_YELLOW}[DRY RUN]${COLOR_RESET} $src -> $dst"
            continue
        fi
        if mkdir -p -- "$(dirname "$dest_root/$dst")" 2>/dev/null && mv -n -- "$root/$src" "$dest_root/$dst" 2>/dev/null && [[ ! -e "$root/$src" ]]; then
            undo_record "$root/$src" "$dest_root/$dst"
            moved=$(( moved + 1 )); sdirs["$(dirname "$root/$src")"]=1
            # rename and flatten plans hold only videos; their subtitles follow
            if [[ "$videos" == true ]]; then
                vsrc="$root/$src"
                if [[ "${vsrc%/*}" != "$sub_dir" ]]; then sub_dir="${vsrc%/*}"; _load_subtitle_names "$sub_dir"; fi
                _move_subtitles_of "$vsrc" "$dest_root/$dst"
            fi
        elif [[ ! -d "$root" ]]; then
            dropped=true; left=$(( left + 1 ))
        else
            failed=$(( failed + 1 )); log_error "Could not move: $src"
        fi
        declare -F ui_progress >/dev/null && [[ -t 1 ]] && ui_progress "$cur" "$total" "Moving" 2>/dev/null
    done < <(grep -v '^#' "$planfile")
    progress_break 2>/dev/null

    local d sd
    local cleanup; cleanup="$(sed -n 's/^# cleanup-empty: //p' "$planfile" | head -n 1)"
    [[ "$cleanup" == yes ]] || sdirs=()
    for sd in "${!sdirs[@]}"; do
        d="$sd"
        while [[ "$d" != "$root" && "$d" == "$root"/* ]] && rmdir -- "$d" 2>/dev/null; do d="$(dirname "$d")"; done
    done

    echo ""
    echo -e "${COLOR_BOLD}Moved $moved, already done $done_already, source missing $missing, target exists $conflict, failed $failed${COLOR_RESET}"
    STATS[files_moved]=$(( ${STATS[files_moved]:-0} + moved ))
    if [[ "$dropped" == true ]]; then
        echo -e "${COLOR_RED}The drive dropped partway.${COLOR_RESET} $left move(s) not attempted. Reconnect and run the same command again to resume."
        return 2
    fi
    (( failed > 0 )) && return 1
    (( missing > 0 || conflict > 0 )) && return 3
    [[ "$DRY_RUN" == true ]] || echo -e "${COLOR_GREEN}Plan complete.${COLOR_RESET}"
    return 0
}


# Module loaded successfully
return 0
