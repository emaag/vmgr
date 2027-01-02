#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - LIBRARY VIEW MODULE
#
#   library_gallery  a web page with every movie's cover, details, search and filters.
#                    One file, no internet needed, saved in the library folder itself
#                    (or in ~/.video-manager-logs/gallery when that cannot be written)
#   library_stats    the numbers on the home screen, counted in the background
#
# Reads folder.jpg, 2.jpg and movie.nfo; adds only that page to the library.
#
# Dependencies: core.sh, utils.sh, covers.sh, movies.sh, theme.sh
# Module: gallery.sh
#
################################################################################

# ── Poster wall ───────────────────────────────────────────────────────────────

GALLERY_PAGE="Poster wall.html"

# Path $1 as Windows shows it. wslpath turns a mapped network drive into its network
# address (\\\\server\\share); this gives the drive letter when Windows knows it.
_gallery_windows_path() {
    local p letter
    p="$(wslpath -w "$1" 2>/dev/null)" || return 1
    if [[ "$p" == '\\'* && "$1" =~ ^/mnt/([a-z])(/.*)?$ ]]; then
        letter="${BASH_REMATCH[1]^^}:"
        # cmd.exe grumbles when started in a folder inside WSL; harmless without a C: there
        if [[ "$(cd /mnt/c 2>/dev/null; cmd.exe /c "if exist $letter\\ echo yes" 2>/dev/null </dev/null)" == yes* ]]; then
            p="${BASH_REMATCH[2]:-/}"; p="$letter${p//\//\\}"
        fi
    fi
    printf '%s' "$p"
}

# Path of $1 as a browser on this computer opens it (a Windows browser under WSL)
_gallery_url() {
    local p="$1"
    if command -v wslpath >/dev/null 2>&1; then p="$(_gallery_windows_path "$1")" || p="$1"; p="${p//\\//}"
    elif command -v cygpath >/dev/null 2>&1; then p="$(cygpath -m "$1" 2>/dev/null)" || p="$1"; fi
    case "$p" in
        //*) printf 'file:%s' "$p" ;;       # \\wsl.localhost\... or a network share
        /*)  printf 'file://%s' "$p" ;;
        *)   printf 'file:///%s' "$p" ;;
    esac
}

# Write picture $1, made small, to $2 as a data: address. Empty when there is none.
# Small versions are kept in $3, so the next page is quick.
_gallery_picture() {
    local file="$1" out="$2" cache="$3" small key
    : > "$out"
    [[ -s "$file" ]] || return 0
    key="$( { printf '%s|' "$file"; stat -L -c '%s|%Y' "$file" 2>/dev/null || stat -L -f '%z|%m' "$file"; } | _dup_hash_stdin)"
    small="$cache/$key.jpg"
    if [[ ! -s "$small" ]]; then
        if command -v ffmpeg >/dev/null 2>&1; then
            ffmpeg -v error -y -i "$file" -frames:v 1 -vf "scale=min(420\\,iw):-2" -q:v 5 -update 1 "$small" </dev/null 2>/dev/null
        fi
        if [[ ! -s "$small" ]]; then
            (( $(get_file_size "$file") <= 1048576 )) || return 0
            cp -- "$file" "$small" 2>/dev/null || return 0
        fi
    fi
    { printf 'data:image/jpeg;base64,'; base64 < "$small" | tr -d '\r\n'; } > "$out"
}

# Look through movie folder $1: G_FRONT, G_BACK and G_NFO (paths, empty when missing) and
# G_VIDEOS. Runs no other program: it is called for every movie.
_gallery_scan() {
    local file name front="${COVER_FILENAMES%%,*}" back="${COVER_BACK_FILENAME:-2.jpg}"
    front="${front// /}"
    G_FRONT=""; G_BACK=""; G_NFO=""; G_VIDEOS=()
    for file in "$1"/*; do
        [[ -f "$file" ]] || continue
        name="${file##*/}"; name="${name,,}"
        if [[ "$name" == "${front,,}" ]]; then G_FRONT="$file"
        elif [[ "$name" == "${back,,}" ]]; then G_BACK="$file"
        elif [[ "$name" == *.nfo ]]; then [[ -z "$G_NFO" || "$name" == movie.nfo ]] && G_NFO="$file"
        elif is_video_file "$file"; then G_VIDEOS+=("$file"); fi
    done
}

# Total size of the files given
_gallery_size() {
    (( $# > 0 )) || { echo 0; return; }
    { stat -L -c %s "$@" 2>/dev/null || stat -L -f %z "$@" 2>/dev/null; } | awk '{ t += $1 } END { printf "%.0f\n", t }'
}

# A small still of video $1 to $2 as a data: address, kept in $3. Empty when there is none.
_gallery_still() {
    local file="$1" small key at
    : > "$2"
    command -v ffmpeg >/dev/null 2>&1 && ! is_online_only "$file" || return 0
    key="$( { printf 'still|%s|' "$file"; stat -L -c '%s|%Y' "$file" 2>/dev/null || stat -L -f '%z|%m' "$file"; } | _dup_hash_stdin)"
    small="$3/$key.jpg"
    # a minute in is past the titles; short videos have no such moment
    for at in 60 8 0; do
        [[ -s "$small" ]] && break
        ffmpeg -v error -y -ss "$at" -i "$file" -frames:v 1 -vf "scale=min(420\\,iw):-2" -q:v 6 -update 1 "$small" </dev/null 2>/dev/null
    done
    [[ -s "$small" ]] || return 0
    { printf 'data:image/jpeg;base64,'; base64 < "$small" | tr -d '\r\n'; } > "$2"
}

# Collect one loose video into a line for _gallery_json, like _gallery_movie does for a
# folder. Its picture is one with the same name beside it, or else a still.
_gallery_loose() {
    local file="$1" work="$2" cache="$3" name stem line pic="" nfo="" i
    name="${file##*/}"; stem="${file%.*}"
    mkdir -p "$work"; : > "$work/front"
    for i in "$stem.jpg" "$stem-poster.jpg" "$stem.png"; do [[ -s "$i" ]] && { pic="$i"; break; }; done
    if [[ -z "$pic" ]]; then _gallery_still "$file" "$work/front" "$cache"
    elif [[ "$GALLERY_LINKED" == true ]]; then printf '%s' ".${pic#"$MOVIE_ROOT"}" > "$work/front"
    else _gallery_picture "$pic" "$work/front" "$cache"; fi
    [[ -s "$stem.nfo" ]] && nfo="$stem.nfo"
    printf -v line '%s\x1f' "${name%.*}" "$name" "" "$name" 1 "$(_gallery_size "$file")" "$(_browser_mtime "$file")" loose
    printf '%s' "${line//[$'\n\r']/ }"
    [[ -n "$nfo" ]] && head -c 1048576 "$nfo" 2>/dev/null | base64 | tr -d '\r\n'
    printf '\x1f'; cat "$work/front"
    printf '\x1f\n'
}

# Collect one movie folder into a line for _gallery_json: fields separated by \x1f.
# $2 = work folder, $3 = picture cache
_gallery_movie() {
    local dir="$1" work="$2" cache="$3" rel inside line G_FRONT G_BACK G_NFO
    local -a G_VIDEOS
    rel="$(_movie_rel "$dir")"; inside="${dir#"$MOVIE_ROOT"}"
    _gallery_scan "$dir"
    mkdir -p "$work"
    if [[ "$GALLERY_LINKED" == true ]]; then
        # the page sits in the library: point at the covers instead of copying them
        printf '%s' "${G_FRONT:+.${G_FRONT#"$MOVIE_ROOT"}}" > "$work/front"
        printf '%s' "${G_BACK:+.${G_BACK#"$MOVIE_ROOT"}}" > "$work/back"
    else
        _gallery_picture "$G_FRONT" "$work/front" "$cache"
        _gallery_picture "$G_BACK" "$work/back" "$cache"
    fi
    printf -v line '%s\x1f' "${dir##*/}" "$rel" "$inside" "${G_VIDEOS[0]##*/}" "${#G_VIDEOS[@]}" \
        "$(_gallery_size "${G_VIDEOS[@]}")" "$(_browser_mtime "$dir")" folder
    printf '%s' "${line//[$'\n\r']/ }"
    [[ -n "$G_NFO" ]] && head -c 1048576 "$G_NFO" 2>/dev/null | base64 | tr -d '\r\n'
    printf '\x1f'; cat "$work/front"
    printf '\x1f'; cat "$work/back"
    printf '\n'
}

# Turn those lines into JSON, one movie per line. One jq for all: starting it is slow.
# $1 = the library's address
_gallery_json() {
    jq -Rc --arg base "$1" '
        def text: gsub("<!\\[CDATA\\[|\\]\\]>"; "") | gsub("&lt;"; "<") | gsub("&gt;"; ">") | gsub("&quot;"; "\"") | gsub("&(apos|#39);"; "\u0027") | gsub("&amp;"; "&") | gsub("^\\s+|\\s+$"; "");
        def all($s; $t): [$s | match("<\($t)( [^>]*)?>(.*?)</\($t)>"; "gp") | .captures[1].string | text | select(. != "")];
        def link: split("/") | map(@uri) | join("/") | sub("^file%3A"; "file:") | sub("^file:///(?<d>[A-Za-z])%3A"; "file:///\(.d):");
        def picture: if . == "" or startswith("data:") then . else link end;
        split("\u001f") as [$name, $rel, $inside, $video, $count, $size, $added, $kind, $raw, $front, $back]
        | (try ($raw | @base64d) catch "") as $nfo
        | ($nfo | if test("<movie[ >]") then . else "" end) as $nfo
        | ($base + $inside) as $folder
        | ($nfo | gsub("<actor>.*?</actor>"; ""; "p")) as $own
        # "[Studio] 2026-01-02 Title" of a loose video
        | (if $kind == "loose" then ([$name | capture("^\\[(?<studio>[^\\]]+)\\]\\s*(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})?\\s*(?<title>.*)$")][0]) else null end) as $tag
        | {title: (all($own; "title")[0] // (if ($tag.title // "") != "" then $tag.title else null end) // ($name | gsub("\\s*\\((19|20)[0-9]{2}\\)\\s*$"; ""))),
           year: (all($own; "year")[0] // (([$name | match("\\(((19|20)[0-9]{2})\\)") | .captures[0].string])[0]) // ($tag.date // "")[0:4]),
           studio: (all($own; "studio")[0] // $tag.studio // ""), plot: (all($own; "plot")[0] // ""),
           minutes: ((all($own; "runtime")[0] // "0") | [match("[0-9]+").string][0] // "0" | tonumber),
           cast: [all($nfo; "actor")[] | capture("<name>(?<n>.*?)</name>"; "p").n | text], tags: all($own; "genre"), directors: all($own; "director"),
           folder: $rel, url: ($folder + "/" + $video | link), folderUrl: ($folder | link),
           size: ($size | tonumber? // 0), files: ($count | tonumber? // 0), added: ($added | tonumber? // 0), front: ($front | picture), back: ($back | picture)}'
}

# Accent color of the page, from the theme
_gallery_accent() {
    case "${UI_THEME:-ocean}" in
        neon) echo "#ff87ff" ;; cherry) echo "#ff8f9c" ;; midnight) echo "#9a94ff" ;; gold) echo "#f2c230" ;; plain) echo "#e6e6e6" ;; *) echo "#5fd7ff" ;;
    esac
}

# Can the page be saved in library $1? Not over a file of that name that is not ours.
_gallery_can_save_in() {
    local page="$1/$GALLERY_PAGE" try
    [[ ! -e "$page" ]] || head -n 12 "$page" 2>/dev/null | grep -q '<title>Poster wall</title>' || return 1
    try="$(mktemp "$1/.vmgr-page.XXXXXX" 2>/dev/null)" || return 1
    rm -f -- "$try"
}

# Build the page for the library at $1. Leaves its path in GALLERY_FILE.
library_gallery() {
    local work cache out i=0 total movies GALLERY_LINKED=false shown
    MOVIE_ROOT="$(cd "$1" 2>/dev/null && pwd)" || { log_error "Folder not found: $1"; return 1; }
    command -v jq >/dev/null 2>&1 || { log_error "This needs jq (sudo apt install jq)"; return 1; }
    GALLERY_FILE=""
    _movie_find_dirs "$MOVIE_ROOT"
    # Loose videos, right in this folder, get a card each; folders below it one per folder
    local -a loose=() dirs=()
    local file kind=movies
    for file in "$MOVIE_ROOT"/*; do [[ -f "$file" ]] && is_video_file "$file" && loose+=("$file"); done
    for file in ${MOVIE_DIRS[@]+"${MOVIE_DIRS[@]}"}; do [[ "$file" == "$MOVIE_ROOT" ]] || dirs+=("$file"); done
    MOVIE_DIRS=(${dirs[@]+"${dirs[@]}"} ${loose[@]+"${loose[@]}"})
    (( ${#loose[@]} > ${#dirs[@]} )) && kind=videos
    total=${#MOVIE_DIRS[@]}
    if (( total == 0 )); then log_info "No videos found in: $MOVIE_ROOT"; return 0; fi
    out="${LOG_DIR:-$HOME/.video-manager-logs}/gallery"; cache="$out/pictures"
    mkdir -p "$cache" 2>/dev/null || { log_error "Cannot create $out"; return 1; }
    work="$(mktemp -d)" || return 1
    log_info "Building the poster wall: $(plural "$total" "${kind%s}") in $MOVIE_ROOT"
    local base n k
    if _gallery_can_save_in "$MOVIE_ROOT"; then
        # links from the page's own folder work on any computer, whatever its drive letter
        GALLERY_LINKED=true; base="."
    else
        log_info "The page cannot be saved in $MOVIE_ROOT, so it goes in $out"
        base="$(_gallery_url "$MOVIE_ROOT")"; base="${base%/}"
    fi
    # four at a time
    while (( i < total )); do
        ui_progress "$i" "$total" "Hanging posters" "${MOVIE_DIRS[$i]##*/}"
        for (( k = 0; k < 4 && i + k < total; k++ )); do
            file="${MOVIE_DIRS[$(( i + k ))]}"
            if [[ -d "$file" ]]; then _gallery_movie "$file" "$work/$k" "$cache" > "$work/$k.line" 2>/dev/null &
            else _gallery_loose "$file" "$work/$k" "$cache" > "$work/$k.line" 2>/dev/null & fi
        done
        wait
        for (( n = 0; n < k; n++ )); do cat "$work/$n.line"; done >> "$work/lines"
        i=$(( i + k ))
    done
    ui_progress "$total" "$total" "Hanging posters"
    _gallery_json "$base" < "$work/lines" > "$work/movies"
    [[ -s "$work/movies" ]] || { rm -rf -- "$work"; log_error "Nothing could be read in $MOVIE_ROOT"; return 1; }
    progress_break
    if [[ "$GALLERY_LINKED" == true ]]; then out="${MOVIE_ROOT%/}/$GALLERY_PAGE"
    else out="$out/$(_undo_slug "${MOVIE_ROOT##*/}").html"; fi
    {
        _gallery_page_top | sed "s/@ACCENT@/$(_gallery_accent)/"
        # "<" is escaped, so nothing in a title or plot can end the script block
        {
            printf '{"root":%s,"kind":"%s","movies":[' "$(jq -n --arg root "$MOVIE_ROOT" '$root')" "$kind"
            paste -sd, "$work/movies"
            printf ']}\n'
        } | tr -d '\r' | sed 's/</\\u003c/g'
        _gallery_page_bottom
    } > "$work/page" && mv -f -- "$work/page" "$out" 2>/dev/null || { rm -rf -- "$work"; log_error "Could not write $out"; return 1; }
    movies="$(wc -l < "$work/movies" | tr -d ' ')"
    rm -rf -- "$work"
    GALLERY_FILE="$out"
    STATS[gallery_movies]=$movies
    (( movies < total )) && log_warning "$(plural $(( total - movies )) movie) could not be read and is not on the wall"
    shown="$out"
    command -v wslpath >/dev/null 2>&1 && shown="$(_gallery_windows_path "$out")"
    log_success "Poster wall ready: ${shown:-$out}"
    return 0
}

# Show the page in the browser
gallery_open() {
    local file="${1:-$GALLERY_FILE}"
    [[ -s "$file" ]] || return 1
    if command -v wslpath >/dev/null 2>&1 && command -v explorer.exe >/dev/null 2>&1; then
        explorer.exe "$(_gallery_windows_path "$file")" >/dev/null 2>&1 &
        return 0
    fi
    _reddit_open_url "$file" || { log_info "Open this file in your browser: $file"; return 1; }
}

_gallery_page_top() {
    cat <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>Poster wall</title>
<style>
:root { --accent: @ACCENT@; --ground: #0c0b10; --raised: #17151d; --line: #2b2833; --ink: #f3f0f7; --soft: #a49eb1; }
* { box-sizing: border-box; }
body { margin: 0; background: var(--ground); color: var(--ink); font: 15px/1.5 system-ui, "Segoe UI", sans-serif; }
button, input, select { font: inherit; color: inherit; }
:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
header { padding: 28px clamp(16px, 4vw, 56px) 8px; display: flex; flex-wrap: wrap; gap: 4px 28px; align-items: baseline; }
h1 { margin: 0; font-size: clamp(26px, 4vw, 40px); line-height: 1.1; letter-spacing: -.02em; font-weight: 750; }
#facts { color: var(--soft); font-variant-numeric: tabular-nums; }
.bar { position: sticky; top: 0; z-index: 2; display: flex; flex-wrap: wrap; gap: 8px; padding: 14px clamp(16px, 4vw, 56px); background: color-mix(in srgb, var(--ground) 92%, transparent); backdrop-filter: blur(10px); }
.bar input, .bar select, .bar button { height: 38px; padding: 0 12px; background: var(--raised); border: 1px solid var(--line); border-radius: 8px; }
.bar input { flex: 1 1 220px; min-width: 0; }
.bar select { max-width: 190px; flex: 0 1 auto; }
.bar button { cursor: pointer; }
.bar button:hover, .bar button[aria-pressed="true"] { border-color: var(--accent); color: var(--accent); }
#wall { list-style: none; margin: 0; padding: 12px clamp(16px, 4vw, 56px) 64px; display: grid; gap: 26px 18px; grid-template-columns: repeat(auto-fill, minmax(158px, 1fr)); }
.movie { display: block; width: 100%; padding: 0; border: 0; background: none; text-align: left; cursor: pointer; }
.poster { display: grid; place-items: center; aspect-ratio: 7 / 10; border-radius: 6px; overflow: hidden; background: var(--raised); box-shadow: 0 10px 24px rgb(0 0 0 / .45); transition: transform .18s ease, box-shadow .18s ease; }
.poster img { width: 100%; height: 100%; object-fit: cover; display: block; }
.wide #wall { grid-template-columns: repeat(auto-fill, minmax(min(250px, 100%), 1fr)); }
.wide #wall .poster { aspect-ratio: 16 / 9; }
.poster span { padding: 14px; font-size: 19px; line-height: 1.2; font-weight: 700; text-align: center; color: var(--accent); overflow-wrap: anywhere; }
.movie:hover .poster, .movie:focus-visible .poster { transform: translateY(-5px); box-shadow: 0 0 0 2px var(--accent), 0 18px 34px rgb(0 0 0 / .6); }
.movie strong { display: block; margin-top: 10px; font-weight: 600; line-height: 1.3; overflow-wrap: anywhere; }
.movie small { color: var(--soft); font-size: 13px; }
.blur img { filter: blur(22px); }
#none { padding: 60px 16px; text-align: center; color: var(--soft); }
dialog { width: min(980px, calc(100vw - 24px)); max-height: calc(100dvh - 24px); padding: 0; border: 1px solid var(--line); border-radius: 14px; background: var(--raised); color: var(--ink); overflow: auto; }
dialog::backdrop { background: rgb(5 4 8 / .82); }
.sheet { display: grid; grid-template-columns: minmax(0, 300px) minmax(0, 1fr); gap: 28px; padding: 28px; }
.pictures { display: grid; gap: 12px; align-content: start; }
.pictures img { width: 100%; border-radius: 6px; display: block; }
.sheet h2 { margin: 0 40px 4px 0; font-size: 28px; line-height: 1.15; letter-spacing: -.01em; overflow-wrap: anywhere; }
.sheet p { margin: 0 0 14px; max-width: 65ch; }
.soft { color: var(--soft); }
.names { display: flex; flex-wrap: wrap; gap: 6px; margin: 0 0 16px; }
.names button { padding: 4px 11px; border: 1px solid var(--line); border-radius: 99px; background: none; cursor: pointer; font-size: 14px; }
.names button:hover { border-color: var(--accent); color: var(--accent); }
.go { display: flex; flex-wrap: wrap; gap: 10px; margin: 6px 0 14px; }
.go a, .go button { padding: 9px 18px; border-radius: 8px; text-decoration: none; font-weight: 600; border: 1px solid var(--line); color: var(--ink); }
.go button { background: none; cursor: pointer; }
.go textarea { position: fixed; opacity: 0; }
.go a:first-child { background: var(--accent); border-color: var(--accent); color: #0c0b10; }
.path { font: 13px/1.5 ui-monospace, Consolas, monospace; color: var(--soft); overflow-wrap: anywhere; }
#close { position: absolute; top: 14px; right: 14px; width: 38px; height: 38px; border: 1px solid var(--line); border-radius: 50%; background: var(--ground); cursor: pointer; }
@media (max-width: 640px) {
  #wall { grid-template-columns: repeat(auto-fill, minmax(128px, 1fr)); gap: 20px 12px; }
  .bar { position: static; } .bar select { flex: 1 1 130px; max-width: none; }
  .sheet { grid-template-columns: minmax(0, 1fr); padding: 18px; } .pictures { grid-template-columns: 1fr 1fr; padding-right: 46px; }
}
@media (prefers-reduced-motion: reduce) { .poster { transition: none; } .movie:hover .poster { transform: none; } }
</style>
</head>
<body>
<header><h1 id="name"></h1><div id="facts"></div></header>
<div class="bar">
  <input id="q" type="search" placeholder="Search titles, cast, studios" aria-label="Search titles, cast and studios">
  <select id="studio" aria-label="Studio"></select>
  <select id="cast" aria-label="Cast"></select>
  <select id="tag" aria-label="Tag"></select>
  <select id="sort" aria-label="Order">
    <option value="title">Title</option><option value="new">Newest release</option><option value="old">Oldest release</option>
    <option value="added">Recently added</option><option value="size">Largest</option><option value="long">Longest</option>
  </select>
  <button id="random" type="button">Surprise me</button>
  <button id="blur" type="button" aria-pressed="false">Blur covers</button>
</div>
<ul id="wall"></ul>
<p id="none" hidden>No movie fits that. Clear the search or a filter.</p>
<dialog id="card" aria-labelledby="card-title"><button id="close" type="button" aria-label="Close">✕</button><div class="sheet" id="sheet"></div></dialog>
<script type="application/json" id="data">
HTML
}

_gallery_page_bottom() {
    cat <<'HTML'
</script>
<script>
(() => {
  const data = JSON.parse(document.getElementById('data').textContent), all = data.movies;
  const $ = id => document.getElementById(id);
  // text only, never markup: titles and plots come from elsewhere
  const make = (tag, props = {}, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids); return e; };
  const size = n => n >= 1e12 ? (n / 1e12).toFixed(1) + ' TB' : n >= 1e9 ? (n / 1e9).toFixed(1) + ' GB' : Math.round(n / 1e6) + ' MB';
  const time = m => m >= 60 ? Math.floor(m / 60) + ' h ' + (m % 60 ? m % 60 + ' min' : '') : m + ' min';
  const sum = (list, key) => list.reduce((t, m) => t + m[key], 0);
  const base = data.root.split('/').filter(Boolean).pop() || 'Library';
  const kind = data.kind || 'movies';     // or videos: mostly loose files, with stills
  document.body.classList.toggle('wide', kind === 'videos');
  document.title = base + ' · Poster wall';
  $('name').textContent = base[0].toUpperCase() + base.slice(1);

  const fill = (id, label, get) => {
    const count = new Map();
    all.forEach(m => new Set(get(m)).forEach(v => v && count.set(v, (count.get(v) || 0) + 1)));
    $(id).append(make('option', { value: '', textContent: label }),
      ...[...count].sort((a, b) => a[0].localeCompare(b[0])).map(([v, n]) => make('option', { value: v, textContent: v + ' (' + n + ')' })));
    $(id).hidden = count.size === 0;
  };
  fill('studio', 'All studios', m => [m.studio]); fill('cast', 'Whole cast', m => m.cast); fill('tag', 'All tags', m => m.tags);

  const orders = {
    title: (a, b) => a.title.localeCompare(b.title, undefined, { numeric: true }),
    new: (a, b) => (b.year || 0) - (a.year || 0), old: (a, b) => (a.year || 9999) - (b.year || 9999),
    added: (a, b) => b.added - a.added, size: (a, b) => b.size - a.size, long: (a, b) => b.minutes - a.minutes
  };
  let shown = [];
  const draw = () => {
    const words = $('q').value.toLowerCase().split(/\s+/).filter(Boolean), st = $('studio').value, ca = $('cast').value, ta = $('tag').value;
    shown = all.filter(m => (!st || m.studio === st) && (!ca || m.cast.includes(ca)) && (!ta || m.tags.includes(ta)) &&
      words.every(w => (m.title + ' ' + m.studio + ' ' + m.year + ' ' + m.cast.join(' ') + ' ' + m.folder).toLowerCase().includes(w)))
      .sort((a, b) => orders[$('sort').value](a, b) || orders.title(a, b));
    $('wall').replaceChildren(...shown.map(m => {
      const b = make('button', { className: 'movie', type: 'button' },
        make('div', { className: 'poster' }, m.front ? make('img', { src: m.front, alt: '', loading: 'lazy' }) : make('span', { textContent: m.title })),
        make('strong', { textContent: m.title }), make('small', { textContent: [m.year, m.studio].filter(Boolean).join(' · ') }));
      b.addEventListener('click', () => open(m));
      return make('li', {}, b);
    }));
    $('none').hidden = shown.length > 0;
    const minutes = sum(shown, 'minutes');
    $('facts').textContent = [shown.length === all.length ? all.length + (all.length === 1 ? ' ' + kind.slice(0, -1) : ' ' + kind) : shown.length + ' of ' + all.length + ' ' + kind,
      size(sum(shown, 'size')), minutes ? time(minutes) + ' to watch' : ''].filter(Boolean).join(' · ');
  };
  const names = (label, list, id) => list.length ? [make('p', { className: 'soft', style: 'margin-bottom:6px', textContent: label }), make('div', { className: 'names' }, ...list.map(v => {
    const b = make('button', { type: 'button', textContent: v });
    b.addEventListener('click', () => { ['studio', 'cast', 'tag'].forEach(k => $(k).value = ''); $('q').value = ''; $(id).value = v; $('card').close(); draw(); scrollTo(0, 0); });
    return b;
  }))] : [];
  // the path of a link as File Explorer (or a file manager) takes it: L:\\Films\\One
  const pathOf = href => {
    const u = new URL(href, location.href), p = decodeURIComponent(u.pathname);
    if (/^\/[A-Za-z]:/.test(p)) return p.slice(1).replace(/\//g, '\\');
    if (u.host || p.startsWith('//')) return '\\\\' + (u.host + p).replace(/^\/+/, '').replace(/\//g, '\\');
    return p;
  };
  const copyPath = async (button, text) => {
    let done = false;
    try { await navigator.clipboard.writeText(text); done = true; } catch {
      // older way, for browsers that keep the clipboard from local pages
      const box = make('textarea', { value: text }); button.after(box); box.select();
      try { done = document.execCommand('copy'); } catch {}
      box.remove(); button.focus();
    }
    if (!done) { prompt('Copy this path:', text); return; }
    button.textContent = 'Copied';
    setTimeout(() => button.textContent = 'Copy path', 1500);
  };
  const open = m => {
    const copy = make('button', { type: 'button', textContent: 'Copy path', title: 'Copy the folder, to paste in File Explorer' });
    copy.addEventListener('click', () => copyPath(copy, pathOf(m.folderUrl)));
    const pics = make('div', { className: 'pictures' }, ...[m.front, m.back].filter(Boolean).map((src, i) => make('img', { src, alt: i ? 'Back cover' : 'Front cover' })));
    if (!m.front) pics.append(make('div', { className: 'poster' }, make('span', { textContent: m.title })));
    $('sheet').replaceChildren(pics, make('div', {},
      make('h2', { id: 'card-title', textContent: m.title }),
      make('p', { className: 'soft', textContent: [m.year, m.studio, m.minutes ? time(m.minutes) : '', size(m.size), m.files > 1 ? m.files + ' videos' : ''].filter(Boolean).join(' · ') }),
      make('div', { className: 'go' }, make('a', { href: m.url, target: '_blank', rel: 'noopener', textContent: 'Play' }), make('a', { href: m.folderUrl, target: '_blank', rel: 'noopener', textContent: 'Open folder' }), copy),
      ...(m.plot ? [make('p', { textContent: m.plot })] : []),
      ...names('Cast', m.cast, 'cast'), ...names('Studio', m.studio ? [m.studio] : [], 'studio'), ...names('Tags', m.tags, 'tag'),
      ...(m.directors.length ? [make('p', { className: 'soft', textContent: 'Directed by ' + m.directors.join(', ') })] : []),
      make('div', { className: 'path', textContent: m.folder })));
    $('card').showModal(); $('card').scrollTop = 0;
  };
  $('close').addEventListener('click', () => $('card').close());
  $('card').addEventListener('click', e => { if (e.target === $('card')) $('card').close(); });
  ['q', 'studio', 'cast', 'tag', 'sort'].forEach(id => $(id).addEventListener('input', draw));
  $('random').addEventListener('click', () => shown.length && open(shown[Math.floor(Math.random() * shown.length)]));
  const blur = on => { document.body.classList.toggle('blur', on); $('blur').setAttribute('aria-pressed', on); try { localStorage.setItem('vmgr-blur', on ? 1 : ''); } catch {} };
  $('blur').addEventListener('click', () => blur(!document.body.classList.contains('blur')));
  let was = ''; try { was = localStorage.getItem('vmgr-blur'); } catch {}
  blur(!!was);
  addEventListener('keydown', e => { if (e.key === '/' && document.activeElement !== $('q') && !$('card').open) { e.preventDefault(); $('q').focus(); } });
  draw();
})();
</script>
</body>
</html>
HTML
}

# ── Home screen numbers ───────────────────────────────────────────────────────

_library_stats_file() { printf '%s/library-stats' "${LOG_DIR:-$HOME/.video-manager-logs}"; }

# Count the library at $1 and save the numbers for the home screen
library_stats() {
    local dir size=0 videos=0 covers=0 details=0 tmp stats G_FRONT G_BACK G_NFO
    local -a G_VIDEOS
    local root; root="$(cd "$1" 2>/dev/null && pwd)" || return 1
    stats="$(_library_stats_file)"
    _movie_find_dirs "$root"
    for dir in "${MOVIE_DIRS[@]}"; do
        _gallery_scan "$dir"
        videos=$(( videos + ${#G_VIDEOS[@]} )); size=$(( size + $(_gallery_size "${G_VIDEOS[@]}") ))
        [[ -n "$G_FRONT" ]] && covers=$(( covers + 1 ))
        [[ -n "$G_NFO" ]] && details=$(( details + 1 ))
    done
    tmp="$(mktemp "$stats.XXXXXX" 2>/dev/null)" || return 1
    printf 'root=%s\nmovies=%s\nvideos=%s\nsize=%s\ncovers=%s\ndetails=%s\n' "$root" "${#MOVIE_DIRS[@]}" "$videos" "$size" "$covers" "$details" > "$tmp"
    mv -f -- "$tmp" "$stats"
}

# Count again in the background when the numbers are older than $1 minutes (default 10)
library_stats_refresh() {
    local root stats now made
    root="$(ui_pref library)"
    [[ -n "$root" && -d "$root" ]] || return 0
    stats="$(_library_stats_file)"
    now="$(date +%s)"; made="$(_browser_mtime "$stats")"
    grep -qxF "root=$root" "$stats" 2>/dev/null && (( now - ${made:-0} < ${1:-10} * 60 )) && return 0
    [[ -n "${LIBRARY_STATS_PID:-}" ]] && kill -0 "$LIBRARY_STATS_PID" 2>/dev/null && return 0
    ( library_stats "$root" ) </dev/null >/dev/null 2>&1 &
    LIBRARY_STATS_PID=$!
    disown "$LIBRARY_STATS_PID" 2>/dev/null
    # A small library is counted before the menu is drawn, so its numbers show right away
    local i
    for (( i = 0; i < 12; i++ )); do
        grep -qxF "root=$root" "$stats" 2>/dev/null && break
        sleep 0.1
    done
    return 0
}

# The library at a glance, for the main menu
show_library_glance() {
    local root line key value movies=0 size=0 covers=0 details=0 of="" bar plain favs missing
    root="$(ui_pref library)"
    if [[ -z "$root" ]]; then
        printf '  %sNew here? Press ? for a short guide. To see your library here: L, then M%s\n\n' "$UI_DIM" "$COLOR_RESET"
        return 0
    fi
    while IFS='=' read -r key value; do
        case "$key" in
            root) of="$value" ;;
            movies|size|covers|details) [[ "$value" =~ ^[0-9]+$ ]] && printf -v "$key" '%s' "$value" ;;
        esac
    done < <(cat "$(_library_stats_file)" 2>/dev/null)
    _ui_short_path "$root" 50 line
    if [[ ! -d "$root" ]]; then
        printf '  %s%s is not connected%s\n\n' "$UI_WARN" "$line" "$COLOR_RESET"; return 0
    elif [[ "$of" != "$root" ]]; then
        printf '  %sCounting %s...%s\n\n' "$UI_DIM" "$line" "$COLOR_RESET"; return 0
    fi
    printf '  %s%s%s  %s%s  %s  %s%s\n' "$COLOR_BOLD" "$(plural "$movies" movie)" "$COLOR_RESET" "$UI_DIM" "$(format_bytes "$size")" "$UI_SEP" "$line" "$COLOR_RESET"
    if (( movies > 0 )); then
        _ui_bar "$covers" "$movies" 24 bar plain;  printf '  %sCovers  %s  %s\n' "$UI_DIM" "$COLOR_RESET" "$bar"
        _ui_bar "$details" "$movies" 24 bar plain; printf '  %sDetails %s  %s\n' "$UI_DIM" "$COLOR_RESET" "$bar"
    fi
    favs="$(reddit_favorites_list | wc -l | tr -d ' ')"
    (( favs > 0 )) && printf '  %s%s to update in the Reddit Downloader (7)%s\n' "$UI_DIM" "$(plural "$favs" "Reddit favourite")" "$COLOR_RESET"
    echo ""
}

# Module loaded successfully
return 0
