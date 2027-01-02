#!/usr/bin/env bash
#
# Video Manager Ultimate - Sort Module
# Part of the modular video management system
#
# Sorts new videos into folders that exist already: first by star (one folder per name),
# then by studio (one folder per studio). Nothing inside those folders is changed, no
# folder is made there, and nothing is overwritten.
# What has no folder stays, but more than SORT_GROUP_OVER of one star or studio get a
# folder of their own among the new videos. A video whose name is taken in the folder it
# belongs in goes to "dupes" there.
#
# Dependencies: core.sh, logging.sh, utils.sh, file-ops.sh (subtitles), theme.sh
#

SORT_GROUP_OVER="${SORT_GROUP_OVER:-5}"
SORT_DUPES="dupes"

# Names of the folders directly in $1 that can receive videos. With ls -p and not find,
# which asks a network drive about every folder by itself (7 seconds for 100 of them).
_sort_folders() {
    ls -1p -- "${1%/}/" 2>/dev/null | sed -n 's|/$||p' |
        grep -ivxE 'full|tmp|temp|sort|incoming|dupes' | LC_ALL=C sort -f
}

# Match video names against the folders. Reads lines "S<TAB>star", "T<TAB>studio" and
# "F<TAB>number<TAB>file name"; prints "number<TAB>star|studio|like<TAB>folder[<TAB>tag]".
#   star    the folder's name is in the file name, as whole words
#   studio  the folder's name is the [Tag] in front, apart from spaces, dots and capitals
#   like    the tag only begins with the folder's name: "BrazzersExxtra" and "Brazzers"
_sort_match() {
    awk -F '\t' '
        function words(s) { s = tolower(s); gsub(/[^a-z0-9]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
        function tight(s) { s = tolower(s); gsub(/[^a-z0-9]+/, "", s); return s }
        $1 == "S" { if (words($2) != "") { star[++ns] = $2; sw[ns] = words($2); st[ns] = tight($2) }; next }
        $1 == "T" { if (tight($2) != "") { studio[++nt] = $2; tt[nt] = tight($2) }; next }
        $1 == "F" {
            name = $3; sub(/\.[^.]*$/, "", name)
            text = " " words(name) " "; best = 0
            # the star named first; of two that start there, the longer name
            for (i = 1; i <= ns; i++) {
                p = index(text, " " sw[i] " ")
                if (!p && st[i] != sw[i]) p = index(text, " " st[i] " ")
                if (p && (!best || p < at || (p == at && length(sw[i]) > length(sw[best])))) { best = i; at = p }
            }
            if (best) { print $2 "\tstar\t" star[best]; next }
            tag = ""
            if (match(name, /^\[[^]]+\]/)) tag = substr(name, 2, RLENGTH - 2)
            else if (match(name, /^[A-Za-z0-9]+\.[0-9][0-9]\.[0-9][0-9]\.[0-9][0-9]\./)) tag = substr(name, 1, index(name, ".") - 1)
            sub(/\.com$/, "", tag); key = tight(tag)
            if (key == "") next
            for (i = 1; i <= nt; i++) if (tt[i] == key) { print $2 "\tstudio\t" studio[i]; next }
            best = 0
            for (i = 1; i <= nt; i++) if (length(tt[i]) >= 4 && index(key, tt[i]) == 1 && (!best || length(tt[i]) > length(tt[best]))) best = i
            if (best) print $2 "\tlike\t" studio[best] "\t" key
        }'
}

# Groups among the videos that have no folder. Reads "D<TAB>folder there already" and
# "F<TAB>number<TAB>file name"; prints "number<TAB>star|studio<TAB>folder". A video joins
# a folder that is there; otherwise more than $1 of one star, or else of one studio, make
# a new one. A star is taken to be the two words after the [Studio] tag and the date.
_sort_groups() {
    awk -F '\t' -v over="$1" '
        function words(s) { s = tolower(s); gsub(/[^a-z0-9]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
        function tight(s) { s = tolower(s); gsub(/[^a-z0-9]+/, "", s); return s }
        function capital(s) { return toupper(substr(s, 1, 1)) substr(s, 2) }
        function give(i, kind, folder) { print num[i] "\t" kind "\t" folder; done[i] = 1 }
        BEGIN {
            n = split("a an the my your his her our their i im me you we he she it its this that these is are was be not no on in at with and or of to for from by as up all one two three four five first last new best big hot sexy young cute real part vol volume episode ep scene day step", w, " ")
            for (i = 1; i <= n; i++) common[w[i]] = 1
        }
        $1 == "D" { dir[++nd] = $2; next }
        $1 == "F" {
            num[++nf] = $2; name = $3; sub(/\.[^.]*$/, "", name); text[nf] = " " words(name) " "; tag = ""
            if (match(name, /^\[[^]]+\]/)) { tag = substr(name, 2, RLENGTH - 2); name = substr(name, RLENGTH + 1) }
            else if (match(name, /^[A-Za-z0-9]+\.[0-9][0-9]\.[0-9][0-9]\.[0-9][0-9]\./)) { tag = substr(name, 1, index(name, ".") - 1); name = substr(name, index(name, ".")) }
            sub(/\.com$/, "", tag); key[nf] = tight(tag); label[nf] = tag
            name = words(name); sub(/^([0-9][0-9][0-9][0-9]|[0-9][0-9]) [0-9][0-9] ([0-9][0-9][0-9][0-9]|[0-9][0-9]) /, "", name)
            n = split(name, w, " ")
            if (n >= 2 && w[1] ~ /^[a-z][a-z]+$/ && w[2] ~ /^[a-z][a-z]+$/ && !(w[1] in common) && !(w[2] in common)) {
                pair[nf] = w[1] " " w[2]; called[pair[nf]] = capital(w[1]) " " capital(w[2]); starts[pair[nf]]++
            }
        }
        END {
            for (i = 1; i <= nf; i++) for (d = 1; d <= nd && !done[i]; d++) {
                if (words(dir[d]) ~ / / && index(text[i], " " words(dir[d]) " ")) give(i, "star", dir[d])
                else if (key[i] != "" && key[i] == tight(dir[d])) give(i, "studio", dir[d])
            }
            # the star in most videos first
            while (1) {
                best = ""; most = over
                for (p in starts) if (starts[p] > 1) {
                    n = 0; for (i = 1; i <= nf; i++) if (!done[i] && index(text[i], " " p " ")) n++
                    if (n > most || (n == most && best != "" && p < best)) { most = n; best = p }
                }
                if (best == "") break
                for (i = 1; i <= nf; i++) if (!done[i] && index(text[i], " " best " ")) give(i, "star", called[best])
            }
            for (i = 1; i <= nf; i++) if (!done[i] && key[i] != "") { count[key[i]]++; spelled[key[i] SUBSEP label[i]]++ }
            # named as most of them spell it
            for (i = 1; i <= nf; i++) if (!done[i] && count[key[i]] > over) {
                k = key[i]; n = spelled[k SUBSEP label[i]]
                if (n > top[k]) { top[k] = n; folder[k] = label[i] }
            }
            for (i = 1; i <= nf; i++) if (!done[i] && count[key[i]] > over) give(i, "studio", folder[key[i]])
        }'
}

# Is there a video with tag $2 (lowercase, no spaces) in folder $1 already?
_sort_tag_used_in() {
    ls -1 -- "$1/" 2>/dev/null |
        awk -v key="$2" '{ if (!match($0, /^\[[^]]+\]/)) next
            t = tolower(substr($0, 2, RLENGTH - 2)); gsub(/[^a-z0-9]+/, "", t); if (t == key) { found = 1; exit } }
            END { exit !found }'
}

# Sort the videos in a folder.
# Args: $1 - folder with new videos, $2 - folder of star folders, $3 - folder of studio
#       folders (either may be empty), $4 - true to move, $5 - true to ask first
sort_incoming() {
    local incoming="${1%/}" stars="${2%/}" studios="${3%/}" apply="${4:-false}" ask="${5:-false}"
    local file index kind folder tag dest i leave="" moved=0 failed=0 n_star=0 n_studio=0 n_group=0 n_dupe=0 busy=0 base dir=""
    local -a files=() from=() to=()
    local -A like=() taken=() fresh=() settled=()
    [[ -n "$stars$studios" ]] || { log_error "Say where to sort to: --stars <folder> and/or --studios <folder>"; return 1; }
    for dir in "$incoming" "$stars" "$studios"; do
        [[ -z "$dir" || -d "$dir" ]] || { log_error "Folder not found: $dir"; return 1; }
    done

    log_info "Sorting the videos in: $incoming"
    while IFS= read -r -d '' file; do
        is_video_file "$file" && [[ "$file" != *[$'\n\t']* ]] || continue
        [[ -n "$stars" && "$file" == "$stars"/* || -n "$studios" && "$file" == "$studios"/* ]] && continue
        [[ "$file" == "$incoming/$SORT_DUPES"/* ]] && continue
        files+=("$file")
    done < <(find "$incoming" -type f ! -path '*/.vmgr-trash/*' ! -name '.*' -print0 2>/dev/null | sort -z)
    # still being copied or downloaded
    while IFS= read -r -d '' file; do fresh["$file"]=1; done < <(find "$incoming" -type f -mmin -5 -print0 2>/dev/null)
    STATS[files_processed]=${#files[@]}
    (( ${#files[@]} > 0 )) || { log_info "No videos there"; return 0; }

    # Plan one move: file, folder, and the counter it belongs to
    _sort_plan() {
        settled["$1"]=1
        [[ "${1%/*}" != "$2" ]] || return 0
        # still being copied or downloaded
        if [[ -n "${fresh["$1"]:-}" ]]; then busy=$(( busy + 1 )); return 0; fi
        base="${1##*/}"; dest="$2/$base"
        if [[ -e "$dest" || -n "${taken["$dest"]:-}" ]]; then
            dest="$incoming/$SORT_DUPES/$base"; i=1
            while [[ -e "$dest" || -n "${taken["$dest"]:-}" ]]; do dest="$incoming/$SORT_DUPES/${base%.*} ($((++i))).${base##*.}"; done
            n_dupe=$(( n_dupe + 1 ))
        else
            printf -v "$3" '%s' $(( ${!3} + 1 ))
        fi
        taken["$dest"]=1; from+=("$1"); to+=("$dest")
    }

    while IFS=$'\t' read -r index kind folder tag; do
        case "$kind" in
            star) _sort_plan "${files[$index]}" "$stars/$folder" n_star ;;
            studio) _sort_plan "${files[$index]}" "$studios/$folder" n_studio ;;
            like)
                # only where such videos were put before
                if [[ -z "${like["$tag"]:-}" ]]; then
                    if _sort_tag_used_in "$studios/$folder" "$tag"; then like["$tag"]=yes; else like["$tag"]=no; fi
                fi
                [[ "${like["$tag"]}" == yes ]] && _sort_plan "${files[$index]}" "$studios/$folder" n_studio ;;
        esac
    done < <({ [[ -n "$stars" ]] && _sort_folders "$stars" | sed $'s/^/S\t/'
               [[ -n "$studios" ]] && _sort_folders "$studios" | sed $'s/^/T\t/'
               for i in "${!files[@]}"; do printf 'F\t%s\t%s\n' "$i" "${files[$i]##*/}"; done; } | _sort_match)

    # The loose ones that are left: together when there are many of one star or studio
    while IFS=$'\t' read -r index kind folder; do
        _sort_plan "${files[$index]}" "$incoming/$folder" n_group
    done < <({ _sort_folders "$incoming" | sed $'s/^/D\t/'
               for i in "${!files[@]}"; do
                   file="${files[$i]}"
                   [[ -n "${settled["$file"]:-}" || "${file%/*}" != "$incoming" ]] || printf 'F\t%s\t%s\n' "$i" "${file##*/}"
               done; } | _sort_groups "$SORT_GROUP_OVER")

    echo ""
    for i in "${!from[@]}"; do
        dest="${to[$i]%/*}"; tag=""
        [[ "$dest" == "$incoming"/* && ! -d "$dest" ]] && tag="  (new folder)"
        printf '  %3d  %s\n       %s %s%s\n' $(( i + 1 )) "${from[$i]#"$incoming"/}" "${UI_ARROW:-->}" "$(_sort_short "$dest")" "$tag"
    done
    echo ""
    echo -e "${COLOR_BOLD}$n_star by star, $n_studio by studio, $n_group grouped in ${incoming##*/}, $n_dupe to $SORT_DUPES; $(( ${#files[@]} - ${#from[@]} )) stay where they are${COLOR_RESET}"
    (( busy > 0 )) && log_info "$(plural $busy video) changed in the last 5 minutes and may still be downloading, so left alone"
    (( ${#from[@]} > 0 )) || return 0

    if [[ "$DRY_RUN" == true || "$apply" != true ]]; then
        STATS[files_previewed]=${#from[@]}
        if [[ "$DRY_RUN" == true ]]; then log_info "Dry run complete - nothing was moved"
        else echo -e "${COLOR_YELLOW}Report only. Run again with --apply to move them (Undo puts them back).${COLOR_RESET}"; fi
        return 0
    fi
    if [[ "$ask" == true ]]; then
        ui_ask leave "Numbers to leave where they are (Enter: none)"
        for i in ${leave//[^0-9]/ }; do
            i=$(( 10#$i - 1 )); (( i >= 0 )) && unset "from[$i]" "to[$i]"
        done
        (( ${#from[@]} > 0 )) && ask_yes_no "Move $(plural ${#from[@]} video)?" || { log_info "Nothing was moved"; return 0; }
    fi

    dir=""; _SUBTITLES_MOVED=0
    for i in "${!from[@]}"; do
        file="${from[$i]}"; dest="${to[$i]}"
        if [[ "${file%/*}" != "$dir" ]]; then dir="${file%/*}"; _load_subtitle_names "$dir"; fi
        # only folders among the new videos are ever made
        [[ "$dest" == "$incoming"/* && ! -d "${dest%/*}" ]] && mkdir -- "${dest%/*}" 2>/dev/null
        if [[ -d "${dest%/*}" && ! -e "$dest" ]] && mv -n -- "$file" "$dest" 2>/dev/null && [[ ! -e "$file" ]]; then
            undo_record "$file" "$dest"
            log_message "MOVE" "Success: $file -> $dest"
            _move_subtitles_of "$file" "$dest"
            moved=$(( moved + 1 ))
        else
            failed=$(( failed + 1 )); log_error "Could not move: ${file##*/}"
        fi
    done
    STATS[files_moved]=$moved
    log_success "Moved $(plural $moved video)"
    (( failed == 0 ))
}

# The last two parts of a path: "Stars/Jane Doe"
_sort_short() {
    local parent="${1%/*}"
    printf '%s/%s' "${parent##*/}" "${1##*/}"
}

# Module loaded successfully
return 0
