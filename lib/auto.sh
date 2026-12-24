#!/usr/bin/env bash
#
# Video Manager Ultimate - Automation Module
#
# `auto <dir>` runs the whole pipeline for a drive that keeps dropping, with no
# prompts, so a scheduler (cron, systemd timer) can call it:
#
#   1. resume any plan an earlier run left unfinished
#   2. wait for the drive (--wait seconds), else exit 2 so the next run retries
#   3. catalog the folder (incremental)
#   4. for each task (music, rename, flatten): plan from the catalog, apply it;
#      if the drive drops mid-apply, wait for it and resume (--attempts times)
#   5. catalog again if anything moved
#
# Plans live in <plans>/pending until they finish, then move to <plans>/done. A dry
# run writes its plans to <plans>/dryrun instead, which later runs never apply.
# Hashing is always off: organizing needs tags, not content hashes.
# A plan with moves that cannot happen (name taken, file gone) goes to <plans>/blocked.
# Moves are recorded for undo like any other operation. Only one run at a time
# (a lock folder; a stale lock from a dead process is cleared).
#
# Settings: AUTO_TASKS (default "music"), AUTO_WAIT seconds (default 0),
#           AUTO_ATTEMPTS (default 3), PLAN_DIR (default ~/.video-manager-logs/plans)
#
# Dependencies: core.sh, logging.sh, catalog.sh, music.sh, plan.sh
# Module: auto.sh
#

AUTO_TASKS="${AUTO_TASKS:-music}"
AUTO_WAIT="${AUTO_WAIT:-0}"
AUTO_ATTEMPTS="${AUTO_ATTEMPTS:-3}"

# A folder counts as reachable when it exists, has something in it (an unmounted NAS
# mount point is typically an empty directory) and answers within a few seconds.
_auto_online() { _plan_drive_online "$1" "${AUTO_CHECK_SECONDS:-15}"; }

# Wait up to $2 seconds for $1 to come online. Returns 1 if it does not.
_auto_wait_online() {
    local dir="$1" max="${2:-0}" waited=0
    while ! _auto_online "$dir"; do
        (( waited >= max )) && return 1
        (( waited == 0 )) && log_info "Waiting up to ${max}s for the drive: $dir"
        sleep 5; waited=$(( waited + 5 ))
    done
    return 0
}

_auto_lock() {
    local lock="$1"
    mkdir -p "$(dirname "$lock")" 2>/dev/null
    if mkdir "$lock" 2>/dev/null; then echo $$ > "$lock/pid"; return 0; fi
    local old; old="$(cat "$lock/pid" 2>/dev/null)"
    if [[ -n "$old" ]] && kill -0 "$old" 2>/dev/null; then return 1; fi
    rm -rf "$lock"; mkdir "$lock" 2>/dev/null && echo $$ > "$lock/pid"
}

# Apply one plan with drop-and-resume, then file it. Returns 0 when complete (moved to
# done), 2 when it stays pending, 3 when some moves are impossible (moved to blocked).
_auto_apply() {
    local plan="$1" root="$2" attempt rc
    local plans="${PLAN_DIR:-$HOME/.video-manager-logs/plans}"
    for (( attempt = 1; attempt <= AUTO_ATTEMPTS; attempt++ )); do
        plan_apply "$plan"; rc=$?
        if (( rc == 0 )); then mv -- "$plan" "$plans/done/"; return 0; fi
        if (( rc == 3 )); then
            mkdir -p "$plans/blocked" && mv -- "$plan" "$plans/blocked/"
            log_warning "Some moves could not be made, see $plans/blocked/$(basename "$plan")"
            return 3
        fi
        (( attempt < AUTO_ATTEMPTS )) || break
        log_warning "Not finished (attempt $attempt of $AUTO_ATTEMPTS)"
        _auto_wait_online "$root" "$AUTO_WAIT" || break
    done
    return 2
}

# Args: $1 - folder to maintain
auto_run() {
    local dir="${1%/}"
    local plans="${PLAN_DIR:-$HOME/.video-manager-logs/plans}"
    local pending="$plans/pending" done_dir="$plans/done"
    mkdir -p "$pending" "$done_dir" 2>/dev/null || { log_error "Cannot create $plans"; return 1; }

    _auto_lock "$plans/auto.lock" || { log_warning "Another auto run is already in progress"; return 0; }
    trap 'rm -rf "'"$plans"'/auto.lock"' RETURN

    local failed=0 blocked=0 moved_any=false plan root rc
    # Organizing needs tags, not content hashes. Hashing reads every byte of every file
    # (hours over a network share) and would make an --no-hash catalog look out of date.
    local CATALOG_INCLUDE_HASH=false

    # 1. earlier unfinished plans
    shopt -s nullglob
    for plan in "$pending"/*.plan; do
        root="$(sed -n 's/^# source-root: //p' "$plan" | head -n 1)"
        _auto_online "$root" || { log_info "Pending plan waits for its drive: $(basename "$plan")"; continue; }
        if [[ "$DRY_RUN" == true ]]; then
            log_info "[DRY RUN] Would resume plan: $(basename "$plan")"
            continue
        fi
        log_info "Resuming plan: $(basename "$plan")"
        _auto_apply "$plan" "$root"; rc=$?
        case $rc in 0) moved_any=true ;; 3) blocked=1; moved_any=true ;; *) failed=1 ;; esac
    done
    shopt -u nullglob

    # 2. the drive
    if ! _auto_wait_online "$dir" "$AUTO_WAIT"; then
        log_warning "Drive not connected: $dir (nothing to do; the next run will retry)"
        return 2
    fi

    # 3. catalog
    catalog_drive "$dir" || { log_error "Cataloging failed"; return 1; }

    # 4. tasks
    local task stamp count outdir="$pending"
    # a dry run's plans are for reading only: keeping them out of pending stops the next
    # real run from applying something that was only a preview
    [[ "$DRY_RUN" == true ]] && outdir="$plans/dryrun"
    mkdir -p "$outdir" 2>/dev/null
    stamp="$(date +%Y%m%d-%H%M%S)"
    for task in ${AUTO_TASKS//,/ }; do
        plan="$outdir/${task}-${stamp}.plan"
        case "$task" in
            music)   music_plan "$dir" "$plan" ;;
            rename)  plan_video_rename "$dir" "$plan" ;;
            flatten) plan_video_flatten "$dir" "$plan" ;;
            catalog) continue ;;
            *) log_warning "Unknown auto task: $task (use music, rename, flatten)"; continue ;;
        esac >/dev/null 2>&1 || { log_error "Could not plan: $task"; failed=1; continue; }
        count=$(grep -vc '^#' "$plan" 2>/dev/null); count="${count:-0}"
        if (( count == 0 )); then rm -f -- "$plan"; log_info "$task: nothing to do"; continue; fi
        if [[ "$DRY_RUN" == true ]]; then
            log_info "[DRY RUN] $task: $count move(s) planned: $plan"
            continue
        fi
        log_info "$task: applying $count move(s)"
        _auto_apply "$plan" "$dir"; rc=$?
        case $rc in 0) moved_any=true ;; 3) blocked=1; moved_any=true ;; *) failed=1 ;; esac
    done

    # 5. refresh the catalog so it matches the new layout
    if [[ "$moved_any" == true && "$DRY_RUN" != true ]] && _auto_online "$dir"; then
        catalog_drive "$dir" >/dev/null 2>&1
    fi

    if (( failed )); then
        log_warning "Finished with work left pending in $pending (run again to resume)"
        return 2
    fi
    if (( blocked )); then
        log_warning "Finished, but some moves could not be made: see $plans/blocked"
        return 1
    fi
    log_success "Auto run complete"
    return 0
}

# Module loaded successfully
return 0
