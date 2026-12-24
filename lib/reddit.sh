#!/bin/bash

################################################################################
#
# VIDEO MANAGER ULTIMATE - REDDIT MODULE
#
# Downloads images and videos from a subreddit using the Reddit API.
#
# Reddit blocks unauthenticated requests to the public .json endpoints (HTTP
# 403), so this module authenticates via OAuth2 "app-only" (client
# credentials) auth when credentials are available in ~/.vmgr-reddit.conf.
# Without credentials it falls back to the public RSS feed, which still works
# but is heavily rate limited (roughly one request per minute); HTTP 429
# responses are waited out using the Retry-After / X-Ratelimit-Reset headers.
#
# Handles direct image links, direct video links (mp4/webm), Imgur .gifv
# (rewritten to its .mp4 counterpart), and Reddit-hosted video (v.redd.it),
# which ships video and audio as separate DASH streams that get muxed
# together with ffmpeg when it's available.
#
# Dependencies: core.sh, logging.sh
# Module: reddit.sh
# Version: 3.0.0
#
################################################################################

REDDIT_CONFIG_FILE="$HOME/.vmgr-reddit.conf"
REDDIT_USER_AGENT="vmgr/3.0 (by /u/mosqua)"

# Seconds to wait between requests (downloads and listing pages).
# Override by setting REDDIT_RATE_LIMIT_DELAY in ~/.vmgr-reddit.conf.
REDDIT_RATE_LIMIT_DELAY="${REDDIT_RATE_LIMIT_DELAY:-1}"

# How many times to wait out an HTTP 429 per request, and the longest single
# wait (seconds). Set in ~/.vmgr-reddit.conf to override.
REDDIT_MAX_RETRIES="${REDDIT_MAX_RETRIES:-3}"
REDDIT_MAX_WAIT="${REDDIT_MAX_WAIT:-120}"

# How many files to download at once. Set in ~/.vmgr-reddit.conf to override.
REDDIT_PARALLEL="${REDDIT_PARALLEL:-3}"

# Files already downloaded, one "folder<TAB>address" per line, so one you deleted is not
# fetched again. REDDIT_AGAIN=true (--again) ignores it.
REDDIT_HISTORY_FILE="${REDDIT_HISTORY_FILE:-$HOME/.vmgr-reddit-history}"
REDDIT_AGAIN="${REDDIT_AGAIN:-false}"
# Favourite subreddits, one name per line
REDDIT_FAVORITES_FILE="${REDDIT_FAVORITES_FILE:-$HOME/.vmgr-reddit-favorites}"
# true: stop at the first page that holds nothing new (reddit-update)
REDDIT_STOP_AT_KNOWN="${REDDIT_STOP_AT_KNOWN:-false}"

# Set by _reddit_request / _reddit_fetch_listing (not usable from subshells)
REDDIT_RESPONSE=""
REDDIT_HTTP_STATUS=""

# Load Reddit API credentials from ~/.vmgr-reddit.conf, if present
# Sets REDDIT_CLIENT_ID / REDDIT_CLIENT_SECRET
# Returns: 0 if credentials were loaded, 1 otherwise
_reddit_load_credentials() {
    [[ -f "$REDDIT_CONFIG_FILE" ]] || return 1

    local file_owner
    file_owner=$(stat -c '%U' "$REDDIT_CONFIG_FILE" 2>/dev/null || stat -f '%Su' "$REDDIT_CONFIG_FILE" 2>/dev/null)
    if [[ "$file_owner" != "${USER:-$(id -un)}" ]]; then
        log_warning "Reddit config not owned by current user ($file_owner) — refusing to load: $REDDIT_CONFIG_FILE"
        return 1
    fi

    source "$REDDIT_CONFIG_FILE"
    [[ -n "$REDDIT_CLIENT_ID" && -n "$REDDIT_CLIENT_SECRET" ]]
}

# Obtain an OAuth2 app-only access token
# Sets REDDIT_ACCESS_TOKEN on success
# Returns: 0 on success, 1 on failure
_reddit_get_access_token() {
    _reddit_load_credentials || return 1

    # The credentials go to curl on stdin (-K -), not as -u, so they never appear
    # in the process list.
    local response
    response=$(printf 'user = "%s:%s"\n' "$REDDIT_CLIENT_ID" "$REDDIT_CLIENT_SECRET" | curl -sf -K - -A "$REDDIT_USER_AGENT" \
        -d "grant_type=client_credentials" \
        https://www.reddit.com/api/v1/access_token 2>/dev/null)
    [[ -z "$response" ]] && return 1

    REDDIT_ACCESS_TOKEN=$(echo "$response" | jq -r '.access_token // empty' 2>/dev/null)
    [[ -n "$REDDIT_ACCESS_TOKEN" ]]
}

################################################################################
# API SETUP
################################################################################

# Reddit client IDs are about 14-22 characters and secrets about 26-30, both
# from [A-Za-z0-9_-]. The ranges are loose; Reddit has the final say.
_reddit_valid_client_id()     { [[ "$1" =~ ^[A-Za-z0-9_-]{10,40}$ ]]; }
_reddit_valid_client_secret() { [[ "$1" =~ ^[A-Za-z0-9_-]{16,60}$ ]]; }

# Are credentials saved? (Looks at the file only; does not test them.)
reddit_api_configured() {
    [[ -f "$REDDIT_CONFIG_FILE" ]] \
        && grep -qE '^[[:space:]]*REDDIT_CLIENT_ID=' "$REDDIT_CONFIG_FILE" \
        && grep -qE '^[[:space:]]*REDDIT_CLIENT_SECRET=' "$REDDIT_CONFIG_FILE"
}

# Ask Reddit for a token with the given credentials. Prints one word:
#   ok | rejected | network | error:<http status>
_reddit_test_credentials() {
    local id="$1" secret="$2" body code
    body="$(mktemp)" || { echo "error:tmp"; return 1; }
    code="$(printf 'user = "%s:%s"\n' "$id" "$secret" | curl -s -K - -m 20 -o "$body" -w '%{http_code}' \
        -A "$REDDIT_USER_AGENT" -d "grant_type=client_credentials" \
        https://www.reddit.com/api/v1/access_token 2>/dev/null)"
    case "$code" in
        200)
            if [[ -n "$(jq -r '.access_token // empty' "$body" 2>/dev/null)" ]]; then echo ok; else echo rejected; fi ;;
        401|403) echo rejected ;;
        000|"")  echo network ;;
        *)       echo "error:$code" ;;
    esac
    rm -f "$body"
}

# Save the credentials to ~/.vmgr-reddit.conf (mode 600), keeping any other
# settings already in the file. Both values are checked first, so nothing that
# could be shell code ever reaches a file that is later sourced.
_reddit_write_credentials() {
    local id="$1" secret="$2" file="$REDDIT_CONFIG_FILE" tmp
    _reddit_valid_client_id "$id" && _reddit_valid_client_secret "$secret" || return 1
    tmp="$(umask 077; mktemp "${file}.XXXXXX")" || return 1
    if [[ -f "$file" ]]; then
        grep -vE '^[[:space:]]*(REDDIT_CLIENT_ID|REDDIT_CLIENT_SECRET)=' "$file" > "$tmp"
    else
        cat > "$tmp" <<'CONF'
# Reddit API credentials for vmgr (written by Reddit > Reddit API Setup).
# Optional tuning:
# REDDIT_RATE_LIMIT_DELAY=1   # seconds between downloads
# REDDIT_MAX_RETRIES=3        # times to wait out an HTTP 429
# REDDIT_MAX_WAIT=120         # longest single wait, in seconds
CONF
    fi
    printf 'REDDIT_CLIENT_ID="%s"\nREDDIT_CLIENT_SECRET="%s"\n' "$id" "$secret" >> "$tmp"
    chmod 600 "$tmp" && mv -f "$tmp" "$file"
}

# Remove the saved credentials (other settings stay; an otherwise empty file goes).
_reddit_remove_credentials() {
    local file="$REDDIT_CONFIG_FILE" tmp
    [[ -f "$file" ]] || return 0
    tmp="$(umask 077; mktemp "${file}.XXXXXX")" || return 1
    grep -vE '^[[:space:]]*(REDDIT_CLIENT_ID|REDDIT_CLIENT_SECRET)=' "$file" > "$tmp"
    if grep -qvE '^[[:space:]]*(#|$)' "$tmp"; then
        chmod 600 "$tmp" && mv -f "$tmp" "$file"
    else
        rm -f -- "$tmp" "$file"
    fi
}

# Best-effort: open a URL in the user's browser. Returns 1 if nothing worked.
_reddit_open_url() {
    local url="$1" opener
    for opener in wslview xdg-open open; do
        if command -v "$opener" >/dev/null 2>&1; then
            "$opener" "$url" >/dev/null 2>&1 &
            return 0
        fi
    done
    if command -v explorer.exe >/dev/null 2>&1; then
        explorer.exe "$url" >/dev/null 2>&1 &
        return 0
    fi
    return 1
}

# Explain a failed credential test in plain language.
_reddit_explain_test() {
    case "$1" in
        rejected) echo "Reddit rejected these credentials. Check that the client ID is the short text under the app name, the secret is the long one labelled \"secret\", and the app type is \"script\"." ;;
        network)  echo "Could not reach Reddit, so the credentials could not be checked." ;;
        *)        echo "Reddit answered with an unexpected status (${1#error:})." ;;
    esac
}

# Interactive setup: guide the user through creating a Reddit app, check the
# credentials with a real token request, and save them only if they work.
# Returns 0 if credentials are saved (or already were), 1 otherwise.
reddit_setup_interactive() {
    local apps_url="https://www.reddit.com/prefs/apps"
    if [[ ! -t 0 || ! -t 1 ]]; then
        log_error "Reddit API setup needs a terminal. Create the app at $apps_url and put REDDIT_CLIENT_ID / REDDIT_CLIENT_SECRET in $REDDIT_CONFIG_FILE"
        return 1
    fi
    for tool in curl jq; do
        command -v "$tool" >/dev/null 2>&1 || { log_error "$tool is required for Reddit downloads"; return 1; }
    done

    if reddit_api_configured; then
        _draw_reddit_picker() {
        show_screen "Reddit API Setup"
        ui_section "Status"
        ui_kv "Credentials" "saved in $REDDIT_CONFIG_FILE"
        ui_kv "Downloads" "API: galleries included, normal speed"
        echo ""
        ui_item T "Test the saved login"
        ui_item R "Replace the credentials"
        ui_item D "Delete the credentials"
        ui_prompt "Choose"
        }
        local choice
        ui_pick choice _draw_reddit_picker
        case "$choice" in
            t|T)
                local saved_id saved_secret result
                saved_id="$(grep -E '^[[:space:]]*REDDIT_CLIENT_ID=' "$REDDIT_CONFIG_FILE" | tail -n 1 | sed -E 's/^[^=]*=//; s/^["'\'']//; s/["'\'']?[[:space:]]*$//')"
                saved_secret="$(grep -E '^[[:space:]]*REDDIT_CLIENT_SECRET=' "$REDDIT_CONFIG_FILE" | tail -n 1 | sed -E 's/^[^=]*=//; s/^["'\'']//; s/["'\'']?[[:space:]]*$//')"
                result="$(_reddit_test_credentials "$saved_id" "$saved_secret")"
                if [[ "$result" == ok ]]; then
                    log_success "The saved credentials work"
                    return 0
                fi
                log_error "$(_reddit_explain_test "$result")"
                return 1
                ;;
            d|D)
                if ui_confirm "Delete the saved Reddit credentials?"; then
                    _reddit_remove_credentials && log_success "Credentials deleted; downloads use the public feed again"
                fi
                return 0
                ;;
            r|R) ;;
            *) return 0 ;;
        esac
        echo ""
    else
        show_screen "Reddit API Setup"
        ui_section "Status"
        ui_kv "Credentials" "not set up"
        ui_kv "Downloads" "public feed: slower, and galleries are skipped"
        echo ""
        printf '  %sWith the Reddit API, galleries are downloaded and requests are not rate limited to about one a minute.%s\n' "$UI_DIM" "$COLOR_RESET"
        echo ""
    fi

    ui_section "Create a Reddit app (about two minutes)"
    printf '  1. Open %s (logged in) and click "create another app..."\n' "$apps_url"
    printf '  2. Name: anything (for example vmgr).  Type: script.  Redirect URI: http://localhost:8080\n'
    printf '  3. After saving: the CLIENT ID is the short text under the app name,\n'
    printf '     and the SECRET is the long value labelled "secret".\n'
    echo ""
    if ui_confirm "Open that page in your browser now?" y; then
        _reddit_open_url "$apps_url" || echo "  (could not open a browser; go to $apps_url yourself)"
    fi

    local id secret result
    while true; do
        echo ""
        ui_ask id "Client ID"
        [[ -z "$id" ]] && { log_info "Setup cancelled"; return 1; }
        if ! _reddit_valid_client_id "$id"; then
            log_error "That does not look like a client ID (letters, numbers, _ and -; 10 or more characters)"
            continue
        fi
        ui_ask_secret secret "Client secret (hidden)"
        if ! _reddit_valid_client_secret "$secret"; then
            log_error "That does not look like a client secret (letters, numbers, _ and -; 16 or more characters)"
            continue
        fi

        log_info "Checking the login with Reddit..."
        result="$(_reddit_test_credentials "$id" "$secret")"
        if [[ "$result" == ok ]]; then
            if _reddit_write_credentials "$id" "$secret"; then
                log_success "Reddit login works and is saved to $REDDIT_CONFIG_FILE (readable only by you)"
                log_info "Galleries are now downloaded and the one-request-a-minute limit is gone."
                return 0
            fi
            log_error "Could not write $REDDIT_CONFIG_FILE"
            return 1
        fi

        log_error "$(_reddit_explain_test "$result")"
        if [[ "$result" == network ]]; then
            ui_confirm "Save them anyway, without checking?" n && _reddit_write_credentials "$id" "$secret" && { log_success "Saved to $REDDIT_CONFIG_FILE"; return 0; }
            return 1
        fi
        ui_confirm "Try again?" y || return 1
    done
}

# Work out how long to wait after a 429 from the response headers file $1.
# Prints whole seconds, clamped to [5, REDDIT_MAX_WAIT]; 30 if no usable header.
_reddit_retry_wait() {
    local hdr_file="$1" secs
    secs=$(grep -iE '^(retry-after|x-ratelimit-reset):' "$hdr_file" 2>/dev/null | head -1 | cut -d: -f2 | tr -dc '0-9.')
    secs="${secs%%.*}"
    if [[ -z "$secs" ]]; then
        secs=30
    else
        secs=$(( secs + 2 ))
    fi
    (( secs < 5 )) && secs=5
    (( secs > REDDIT_MAX_WAIT )) && secs=$REDDIT_MAX_WAIT
    echo "$secs"
}

# Explain an HTTP status from Reddit in plain language.
# Args: $1 - status code, $2 - subreddit
_reddit_explain_status() {
    case "$1" in
        000) echo "network error (could not reach Reddit)" ;;
        401) echo "Reddit rejected the API credentials — check ~/.vmgr-reddit.conf" ;;
        403) echo "Reddit refused the request — r/$2 may be private or banned, or the request was blocked (add API credentials to ~/.vmgr-reddit.conf)" ;;
        30[1-8]) echo "r/$2 was not found. Reddit redirected to its search page, which it does for subreddits that do not exist or are not public. Check the spelling" ;;
        404) echo "r/$2 was not found. Check the spelling; Reddit also answers 404 for banned, private and quarantined subreddits when you are not logged in" ;;
        429) echo "Reddit is rate limiting requests — try again in a few minutes (API credentials raise the limit)" ;;
        5??) echo "Reddit is having problems (server error)" ;;
        *)   echo "unexpected response" ;;
    esac
}

# Turn "r/foo", "/r/foo/", or a pasted reddit.com URL into the bare name "foo".
_reddit_normalize_name() {
    sed -E 's#^[[:space:]]+##; s#[[:space:]]+$##; s#^https?://(www\.|old\.)?reddit\.com/##; s#^/+##; s#^[Rr]/##; s#/.*##' <<< "$1"
}

# Subreddit names are letters, digits and underscores, 2 to 21 characters.
_reddit_valid_name() {
    [[ "$1" =~ ^[A-Za-z0-9_]{2,21}$ ]]
}

# Can $1 be created (or does it exist and accept files)? Walks up to the nearest
# existing ancestor and checks it is a writable directory. Creates nothing.
_reddit_dir_creatable() {
    local d="$1"
    while [[ ! -e "$d" && "$d" != "/" && "$d" != "." ]]; do d="$(dirname "$d")"; done
    [[ -d "$d" && -w "$d" ]]
}

# GET $1 (optionally with bearer token $2), waiting out HTTP 429 responses.
# Sets REDDIT_RESPONSE (body) and REDDIT_HTTP_STATUS. Returns 0 only for 200.
# Must be called directly, not inside $(...), so the variables survive.
_reddit_request() {
    local url="$1" token="$2"
    local hdr_file body_file code wait_secs attempt=0
    local -a auth=()
    [[ -n "$token" ]] && auth=(-H "Authorization: bearer $token")

    hdr_file=$(mktemp) || return 1
    body_file=$(mktemp) || { rm -f "$hdr_file"; return 1; }

    while true; do
        code=$(curl -s -D "$hdr_file" -o "$body_file" -w '%{http_code}' \
            -A "$REDDIT_USER_AGENT" "${auth[@]}" --max-time 30 "$url" 2>/dev/null)
        [[ "$code" =~ ^[0-9]{3}$ ]] || code=000

        if [[ "$code" == "429" && $attempt -lt $REDDIT_MAX_RETRIES ]]; then
            wait_secs=$(_reddit_retry_wait "$hdr_file")
            log_warning "Rate limited by Reddit (HTTP 429) — waiting ${wait_secs}s before retrying"
            sleep "$wait_secs"
            attempt=$(( attempt + 1 ))
            continue
        fi
        break
    done

    REDDIT_HTTP_STATUS="$code"
    REDDIT_RESPONSE=$(cat "$body_file")
    rm -f "$hdr_file" "$body_file"
    [[ "$code" == "200" ]]
}

# Fetch a subreddit listing page: JSON via OAuth when we have a token,
# otherwise the public RSS feed.
# Args: $1 - subreddit, $2 - "after" cursor (may be empty), $3 - sort
#       (hot/new/top/rising/controversial, default hot), $4 - time window
#       for top/controversial (hour/day/week/month/year/all, may be empty)
# Sets REDDIT_RESPONSE / REDDIT_HTTP_STATUS; returns 0 on HTTP 200.
_reddit_fetch_listing() {
    local subreddit="$1"
    local after="$2"
    local sort="${3:-hot}"
    local time_window="$4"
    local base_url query

    if [[ -n "$REDDIT_ACCESS_TOKEN" ]]; then
        base_url="https://oauth.reddit.com/r/${subreddit}/${sort}.json"
    else
        base_url="https://www.reddit.com/r/${subreddit}/${sort}.rss"
    fi

    query="?limit=100&raw_json=1"
    [[ -n "$after" ]] && query+="&after=$after"
    if [[ -n "$time_window" && ( "$sort" == "top" || "$sort" == "controversial" ) ]]; then
        query+="&t=$time_window"
    fi

    _reddit_request "${base_url}${query}" "$REDDIT_ACCESS_TOKEN"
}

# Extract downloadable media items from a listing response as NDJSON.
# Each line: {"kind": "...", "id": "...", "url": "...", "alt": [...]}
# kind is one of: image, video, gifv, reddit_video. alt (only when there are any) lists
# Reddit's own saved copies, best first, for when the original is gone.
_reddit_extract_media() {
    jq -c '
        def ext: (sub("\\?.*$"; "") | (capture("\\.(?<e>[A-Za-z0-9]{3,4})$") | .e) // "jpg" | ascii_downcase);
        def item($kind; $id; $url; $alt):
            ($alt | map(select(.url != null and .url != "" and .url != $url))) as $a |
            {kind: $kind, id: $id, url: $url} + (if ($a | length) > 0 then {alt: $a} else {} end);
        .data.children[].data |
        . as $p |
        # a crosspost keeps its media in the original post
        ($p.crosspost_parent_list[0]? // $p) as $o |
        ($p.url? // "") as $url |
        ($o.media.reddit_video.fallback_url // $o.secure_media.reddit_video.fallback_url // null) as $rv |
        ($p.preview.images[0]? // $o.preview.images[0]? // {}) as $img |
        {url: $img.variants.gif.source.url?, ext: "gif"} as $gif |
        {url: $img.variants.mp4.source.url?, ext: "mp4"} as $mp4 |
        {url: $img.source.url?, ext: ($img.source.url? // "" | ext)} as $still |
        # Reddit keeps its own (silent, up to a minute) copy of RedGifs and similar links
        ($p.preview.reddit_video_preview.fallback_url // $o.preview.reddit_video_preview.fallback_url // "" | sub("\\?.*$"; "")) as $copy |
        {url: $copy, ext: "mp4"} as $vid |
        if ($o.is_video == true) and ($rv != null and $rv != "") then
            item("reddit_video"; $p.id; ($rv | sub("\\?.*$"; "")); [])
        elif ($url | test("\\.gifv(\\?.*)?$"; "i")) then
            item("gifv"; $p.id; ($url | sub("\\.gifv(\\?.*)?$"; ".mp4"; "i")); [$mp4, $gif, $vid])
        elif ($url | test("\\.(mp4|webm)(\\?.*)?$"; "i")) then
            item("video"; $p.id; $url; [$mp4, $gif, $vid])
        elif ($url | test("\\.(jpg|jpeg|png|gif|webp)(\\?.*)?$"; "i")) then
            # a still must never stand in for a GIF
            item("image"; $p.id; $url;
                 [$gif, $mp4] + (if ($url | ext) == "gif" then [$vid] else [$still] end))
        elif $copy != "" then
            item("reddit_video"; $p.id; $copy; [])
        elif ($o.is_gallery == true) then
            # Galleries (and crossposts of them): one item per valid image, taken
            # from the original i.redd.it file named by media_id + mime type
            $o as $g |
            $g.gallery_data.items[]? |
            .media_id as $m |
            ($g.media_metadata[$m]? // null) as $md |
            select($md != null and ($md.status // "valid") == "valid") |
            (($md.m // "image/jpg") | sub("^image/"; "") | if . == "jpeg" then "jpg" else . end) as $ext |
            item("image"; $p.id; "https://i.redd.it/" + $m + "." + $ext; [])
        elif ($gif.url // "") != "" then
            # a page (Giphy, Imgur ...) whose animation Reddit has saved
            item("image"; $p.id; $gif.url; [$mp4]) + {name: ($p.id + ".gif")}
        elif ($still.url // "") != "" and
             ($url | test("^https?://((www|m)\\.)?imgur\\.com/[A-Za-z0-9]+/?$|^https?://i\\.reddituploads\\.com/")) then
            # a page that holds a single picture
            item("image"; $p.id; $still.url; []) + {name: ($p.id + "." + $still.ext)}
        else empty end
    ' 2>/dev/null
}

# Sites of the link posts in a listing (stdin) that _reddit_extract_media cannot
# download, one per post. Args: the ids it did take.
_reddit_other_sites() {
    jq -r --arg ids " $* " '
        .data.children[].data
        | select(.is_self != true and (.id as $i | $ids | contains(" " + $i + " ") | not))
        | .domain // empty | sub("^(www|v[0-9]+|m)\\."; "")' 2>/dev/null
}

# Save URL $1 as file $2. Gives up when the transfer stalls, and the file only gets its
# name once complete, so a stopped download is not taken for a finished one later.
_reddit_save() {
    local got
    got="$(curl -sf --connect-timeout 20 --speed-limit 500 --speed-time 45 -w '%{http_code} %{content_type}' \
            -A "$REDDIT_USER_AGENT" -o "$2.part" "$1" 2>/dev/null)" || got=""
    # Hosts answer for deleted files with a redirect or a web page
    if [[ "$got" == 200* && "$got" != *text/html* && -s "$2.part" ]]; then
        mv -f -- "$2.part" "$2"
        return
    fi
    rm -f -- "$2.part"
    return 1
}

# Shared jq filter: classify a post URL into a media item. Expects an object
# with .id and .url on its input; emits the item or nothing.
# shellcheck disable=SC2016
_REDDIT_CLASSIFY_JQ='
    if (.url | test("^https?://v\\.redd\\.it/[A-Za-z0-9]+/?$")) then
        {kind: "vreddit", id: .id, url: (.url | sub("/$"; ""))}
    elif (.url | test("\\.gifv$"; "i")) then
        {kind: "gifv", id: .id, url: (.url | sub("\\.gifv$"; ".mp4"; "i"))}
    elif (.url | test("\\.(mp4|webm)$"; "i")) then
        {kind: "video", id: .id, url: .url}
    elif (.url | test("\\.(jpg|jpeg|png|gif|webp)$"; "i")) then
        {kind: "image", id: .id, url: .url}
    elif (.url | test("^https?://(www\\.)?reddit\\.com/gallery/")) then
        {kind: "gallery", id: .id, url: .url}
    else empty end
'

# Extract downloadable media items from an RSS/Atom listing (stdin) as NDJSON,
# in the same shape as _reddit_extract_media. The feed carries each post's
# target link in a "[link]" anchor; v.redd.it posts come out as kind "vreddit"
# (resolved to a concrete stream later, in _reddit_download_item).
_reddit_extract_media_rss() {
    local tab=$'\t'
    sed 's#<entry>#\
<entry>#g' | \
        sed -nE "s#^<entry>.*&lt;span&gt;&lt;a href=&quot;([^ ]*)&quot;&gt;\\[link\\]&lt;.*<id>t3_([A-Za-z0-9]+)</id>.*#\\2${tab}\\1#p" | \
        sed 's/&amp;amp;/\&/g; s/&amp;/\&/g' | \
        jq -Rc "split(\"\\t\") | {id: .[0], url: .[1]} | ${_REDDIT_CLASSIFY_JQ}" 2>/dev/null
}

# Print the "after" cursor for the next page of a listing response (stdin).
# Args: $1 - "json" or "rss"
_reddit_next_cursor() {
    if [[ "$1" == "rss" ]]; then
        grep -oE '<id>t3_[A-Za-z0-9]+</id>' | tail -1 | sed -E 's#<id>(t3_[A-Za-z0-9]+)</id>#\1#'
    else
        jq -r '.data.after // empty' 2>/dev/null
    fi
}

# Look up the best video filename for a v.redd.it video from its DASH manifest
# (renditions are listed lowest to highest quality).
# Args: $1 - video base directory URL (e.g. https://v.redd.it/<id>)
# Prints the video filename (e.g. CMAF_720.mp4) if found, nothing otherwise
_reddit_find_video_filename() {
    local video_dir="$1"
    local mpd
    mpd=$(curl -sf --max-time 30 -A "$REDDIT_USER_AGENT" "${video_dir}/DASHPlaylist.mpd" 2>/dev/null) || return 1

    echo "$mpd" | awk '/contentType="video"/{p=1} p{print} /<\/AdaptationSet>/{if(p) exit}' | \
        sed -n 's#.*<BaseURL>\([^<]*\)</BaseURL>.*#\1#p' | tail -1
}

# Download a single media item described by a JSON line from _reddit_extract_media
# Args: $1 - JSON item, $2 - output directory
# Returns: 0 on success, 1 on failure, 2 if skipped (already exists),
#          3 if unsupported without API credentials (gallery from the RSS feed)
_reddit_download_item() {
    local item="$1"
    local output_dir="$2"

    local kind id url
    kind=$(jq -r '.kind' <<< "$item")
    id=$(jq -r '.id' <<< "$item")
    url=$(jq -r '.url' <<< "$item")

    # The RSS feed does not list a gallery's images; they need the API
    [[ "$kind" == "gallery" ]] && return 3

    local filename dest
    filename=$(jq -r '.name // empty' <<< "$item")
    if [[ -n "$filename" ]]; then
        :
    elif [[ "$kind" == "reddit_video" || "$kind" == "vreddit" ]]; then
        filename="${id}.mp4"
    else
        filename=$(basename "$url" | sed 's/[?#].*//')
    fi
    # Normalize .jpeg to .jpg for consistency with the rest of the library
    filename=$(sed -E 's/\.jpeg$/.jpg/I' <<< "$filename")
    dest="$output_dir/$filename"

    # Reddit's saved copies of the same post: "url<US>ext" each
    local alts=() alt have
    mapfile -t alts < <(jq -r '.alt[]? | .url + "\u001f" + .ext' <<< "$item")
    for have in "$dest" "${alts[@]/#*$'\x1f'/${dest%.*}.}"; do
        if [[ -f "$have" ]]; then
            log_verbose "Skipped (exists): ${have##*/}"
            return 2
        fi
    done

    if [[ "$kind" == "vreddit" ]]; then
        # RSS gives only https://v.redd.it/<id>; pick the stream from the manifest
        local video_file
        video_file=$(_reddit_find_video_filename "$url")
        if [[ -n "$video_file" ]]; then
            _reddit_download_reddit_video "${url}/${video_file}" "$dest"
        else
            # no manifest: try the usual names, best first
            for video_file in CMAF_1080 CMAF_720 CMAF_480 DASH_1080 DASH_720 DASH_480 DASH_360; do
                _reddit_save "${url}/${video_file}.mp4" "$dest" && break
            done
        fi
    elif [[ "$kind" == "reddit_video" ]]; then
        _reddit_download_reddit_video "$url" "$dest"
    else
        _reddit_save "$url" "$dest"
    fi

    if [[ $? -ne 0 || ! -s "$dest" ]]; then
        for alt in "${alts[@]}"; do
            log_verbose "Original not available, trying Reddit's copy: $url"
            if _reddit_save "${alt%$'\x1f'*}" "${dest%.*}.${alt##*$'\x1f'}"; then
                dest="${dest%.*}.${alt##*$'\x1f'}"; filename="${dest##*/}"
                break
            fi
        done
    fi

    if [[ -s "$dest" ]]; then
        log_verbose "Downloaded: $filename"
        return 0
    else
        log_warning "Failed: $url"
        rm -f "$dest"
        return 1
    fi
}

# Look up the audio track filename for a v.redd.it video from its DASH
# manifest. Reddit has used different naming schemes over time (DASH_audio.mp4,
# CMAF_AUDIO_*.mp4), and posts with no audio track have no <AdaptationSet
# contentType="audio"> at all, so the manifest is the only reliable source.
# Args: $1 - video base directory URL (e.g. https://v.redd.it/<id>)
# Prints the audio filename (e.g. CMAF_AUDIO_128.mp4) if found, nothing otherwise
_reddit_find_audio_filename() {
    local video_dir="$1"
    local mpd
    mpd=$(curl -sf --max-time 30 -A "$REDDIT_USER_AGENT" "${video_dir}/DASHPlaylist.mpd" 2>/dev/null) || return 1

    echo "$mpd" | awk '/contentType="audio"/{p=1} p{print} /<\/AdaptationSet>/{if(p) exit}' | \
        sed -n 's#.*<BaseURL>\([^<]*\)</BaseURL>.*#\1#p' | tail -1
}

# Download and mux a Reddit-hosted video (separate video/audio DASH streams)
# Args: $1 - video (fallback) URL, $2 - destination path
# Returns: 0 on success, 1 on failure
_reddit_download_reddit_video() {
    local video_url="$1"
    local dest="$2"
    local video_dir="${video_url%/*}"
    local audio_filename
    audio_filename=$(_reddit_find_audio_filename "$video_dir")
    local audio_url="${video_dir}/${audio_filename}"

    local tmp_video="${dest}.video.tmp"
    _reddit_save "$video_url" "$tmp_video" || return 1

    if [[ -z "$audio_filename" ]]; then
        # No audio AdaptationSet in the manifest — silent video/gif
        mv "$tmp_video" "$dest"
        return $?
    fi

    if ! command -v ffmpeg &>/dev/null; then
        [[ "$REDDIT_WARNED_NO_FFMPEG" != true ]] && \
            log_warning "ffmpeg not installed — saving Reddit videos without audio (sudo apt install ffmpeg)"
        REDDIT_WARNED_NO_FFMPEG=true
        mv "$tmp_video" "$dest"
        return $?
    fi

    local tmp_audio="${dest}.audio.tmp"
    if _reddit_save "$audio_url" "$tmp_audio"; then
        if ffmpeg -y -loglevel error -i "$tmp_video" -i "$tmp_audio" -c copy -f mp4 "$dest.part" </dev/null 2>/dev/null &&
           mv -f -- "$dest.part" "$dest"; then
            rm -f "$tmp_video" "$tmp_audio"
            return 0
        fi
        # Mux failed (e.g. mismatched codecs) — fall back to video-only
        rm -f "$tmp_audio" "$dest.part"
    fi

    # No audio track (silent video/gif) — keep the video stream as-is
    rm -f "$tmp_audio"
    mv "$tmp_video" "$dest"
}

# Download images and videos from a subreddit
# Args: $1 - subreddit name, $2 - output directory, $3 - max items (default 200),
#       $4 - sort (hot/new/top/rising/controversial, default hot),
#       $5 - time window for top/controversial (hour/day/week/month/year/all)
download_subreddit_images() {
    local subreddit="$1"
    local output_dir="$2"
    local max_images="${3:-200}"
    local sort="${4:-hot}"
    local time_window="$5"

    if [[ -z "$subreddit" || -z "$output_dir" ]]; then
        log_error "Usage: download_subreddit_images <subreddit> <output_dir> [max] [sort] [time]"
        return 1
    fi

    # Normalize common ways of specifying a subreddit ("r/foo", "/r/foo/",
    # a pasted reddit.com URL) into the bare name the Reddit API expects.
    local entered="$subreddit"
    subreddit="$(_reddit_normalize_name "$subreddit")"
    if ! _reddit_valid_name "$subreddit"; then
        log_error "\"${entered}\" is not a valid subreddit name (letters, numbers and underscores, 2-21 characters)"
        return 1
    fi

    if [[ ! "$sort" =~ ^(hot|new|top|rising|controversial)$ ]]; then
        log_error "Invalid sort: $sort (must be hot, new, top, rising, controversial)"
        return 1
    fi

    if [[ -n "$time_window" ]]; then
        if [[ ! "$time_window" =~ ^(hour|day|week|month|year|all)$ ]]; then
            log_error "Invalid time window: $time_window (must be hour, day, week, month, year, all)"
            return 1
        fi
        if [[ "$sort" != "top" && "$sort" != "controversial" ]]; then
            log_warning "Time window ($time_window) ignored — only applies to top/controversial sort"
        fi
    fi

    if ! command -v curl &>/dev/null; then
        log_error "curl is required but not installed"
        return 1
    fi

    if ! command -v jq &>/dev/null; then
        log_error "jq is required but not installed (sudo apt install jq)"
        return 1
    fi

    # The folder is created when the first file is about to be saved, so a failed
    # request never leaves an empty folder behind.
    if ! _reddit_dir_creatable "$output_dir"; then
        log_error "Cannot create the output directory: $output_dir"
        return 1
    fi
    local made_dir=false

    REDDIT_ACCESS_TOKEN=""
    REDDIT_WARNED_NO_FFMPEG=false
    local feed_format=rss
    if _reddit_get_access_token; then
        feed_format=json
        log_verbose "Authenticated with Reddit API"
    elif [[ -f "$REDDIT_CONFIG_FILE" ]]; then
        log_warning "Reddit API authentication failed — using the public RSS feed instead (slower, rate limited). Check the credentials in $REDDIT_CONFIG_FILE"
    else
        log_warning "No Reddit API credentials ($REDDIT_CONFIG_FILE) — using the public RSS feed (slower, rate limited)"
    fi

    if ! command -v ffmpeg &>/dev/null; then
        log_warning "ffmpeg not found — Reddit-hosted videos will be saved without audio"
    fi

    log_info "Downloading up to $max_images items from r/$subreddit (sort: $sort${time_window:+, t=$time_window})"
    log_info "Output: $output_dir"
    log_verbose "Rate limit delay: ${REDDIT_RATE_LIMIT_DELAY}s between requests"
    echo ""

    local downloaded=0
    local skipped=0
    local failed=0
    local galleries=0
    local after="" others="" sites="" before_all=0

    # what an earlier run saved in this folder; a folder that is gone starts afresh
    local history_dir="$output_dir" line
    [[ -d "$output_dir" ]] && history_dir="$(cd "$output_dir" && pwd)"
    [[ "$history_dir" == /* ]] || history_dir="$PWD/$history_dir"
    local -A had=()
    if [[ "$REDDIT_AGAIN" != true && -d "$output_dir" && -r "$REDDIT_HISTORY_FILE" ]]; then
        while IFS= read -r line; do had["$line"]=1; done \
            < <(VMGR_DIR="$history_dir" awk -F'\t' '$1 == ENVIRON["VMGR_DIR"] && $2 != "" { print $2 }' "$REDDIT_HISTORY_FILE")
    fi

    while [[ $downloaded -lt $max_images ]]; do
        if ! _reddit_fetch_listing "$subreddit" "$after" "$sort" "$time_window"; then
            # the API refused or is down: the public feed may still answer
            if [[ "$feed_format" == json && -z "$after" && "$REDDIT_HTTP_STATUS" =~ ^(401|403|429|5..)$ ]]; then
                log_warning "Reddit API answered HTTP $REDDIT_HTTP_STATUS, trying the public feed instead"
                REDDIT_ACCESS_TOKEN=""; feed_format=rss
                continue
            fi
            log_error "Failed to fetch r/$subreddit (HTTP ${REDDIT_HTTP_STATUS}): $(_reddit_explain_status "$REDDIT_HTTP_STATUS" "$subreddit")"
            return 1
        fi
        local response="$REDDIT_RESPONSE"

        local items=()
        if [[ "$feed_format" == "rss" ]]; then
            mapfile -t items < <(echo "$response" | _reddit_extract_media_rss)
        else
            mapfile -t items < <(echo "$response" | _reddit_extract_media)
            others+="$(_reddit_other_sites $(printf '%s\n' "${items[@]}" | jq -r .id 2>/dev/null) <<< "$response")"$'\n'
        fi

        # Pagination cursor (also tells us whether this was the last page)
        after=$(echo "$response" | _reddit_next_cursor "$feed_format")

        if [[ ${#items[@]} -eq 0 && -z "$after" ]]; then
            log_info "No more image/video posts found"
            break
        fi

        # Download in small groups at once. "keys" holds each item's address (for the
        # history) and "saves" the file name it will use: no two of a group may share one.
        local keys=() saves=() known=0 i=0 pids=() group=() g rc busy limit
        mapfile -t keys < <(printf '%s\n' "${items[@]}" | jq -r '.url' 2>/dev/null | tr -d '\r')
        mapfile -t saves < <(printf '%s\n' "${items[@]}" | jq -r '
            if .name then .name elif (.kind | test("^v?reddit")) then .id else (.url | sub("[?#].*$"; "") | sub("^.*/"; "") | sub("\\.[^.]*$"; "")) end
            | ascii_downcase' 2>/dev/null | tr -d '\r')
        while (( i < ${#items[@]} && downloaded < max_images )); do
            if [[ ! -d "$output_dir" ]]; then
                mkdir -p "$output_dir" || { log_error "Cannot create the output directory: $output_dir"; return 1; }
                made_dir=true
            fi
            pids=(); group=(); busy=" "
            limit=$(( max_images - downloaded ))
            (( limit > REDDIT_PARALLEL )) && limit=$REDDIT_PARALLEL
            (( limit < 1 )) && limit=1
            while (( i < ${#items[@]} && ${#pids[@]} < limit )); do
                if [[ -n "${had[${keys[$i]:-none}]:-}" ]]; then
                    known=$(( known + 1 )); i=$(( i + 1 )); continue
                fi
                [[ "$busy" == *" ${saves[$i]:-} "* ]] && break
                busy+="${saves[$i]:-} "
                had["${keys[$i]:-none}"]=1
                _reddit_download_item "${items[$i]}" "$output_dir" &
                pids+=($!); group+=("$i"); i=$(( i + 1 ))
            done
            (( ${#pids[@]} == 0 )) && continue
            for g in "${!pids[@]}"; do
                wait "${pids[$g]}"; rc=$?
                case $rc in
                    0)
                        ((downloaded++))
                        ((STATS[files_downloaded]++))
                        show_progress "$downloaded" "$max_images" "Downloading"
                        ;;
                    2)
                        ((skipped++))
                        ((STATS[files_skipped]++))
                        ;;
                    3) ((galleries++)) ;;
                    *) ((failed++)) ;;
                esac
                if (( rc == 0 || rc == 2 )); then
                    printf '%s\t%s\n' "$history_dir" "${keys[${group[$g]}]}" >> "$REDDIT_HISTORY_FILE" 2>/dev/null
                else
                    unset "had[${keys[${group[$g]}]}]"
                fi
            done
            sleep "$REDDIT_RATE_LIMIT_DELAY"
        done
        before_all=$(( before_all + known ))
        # newest first: once a whole page is known, so is everything after it
        if [[ "$REDDIT_STOP_AT_KNOWN" == true ]] && (( ${#items[@]} > 0 && known == ${#items[@]} )); then break; fi

        [[ -z "$after" ]] && break
        sleep "$REDDIT_RATE_LIMIT_DELAY"
    done

    # e.g. "youtube.com 81, vimeo.com 1"
    sites="$(grep . <<< "$others" | sort | uniq -c | sort -rn | head -n 4 | awk '{ printf "%s%s %d", (NR > 1 ? ", " : ""), $2, $1 }')"

    echo ""
    if [[ $downloaded -eq 0 && $skipped -eq 0 && $before_all -gt 0 && $failed -eq 0 ]]; then
        log_success "Nothing new in r/$subreddit ($before_all already downloaded before; --again fetches them anyway)"
        return 0
    fi
    if [[ $downloaded -eq 0 && $skipped -eq 0 ]]; then
        # Nothing was saved: say why, and do not leave an empty folder we made
        log_warning "Nothing was downloaded from r/$subreddit"
        [[ $galleries -gt 0 ]] && log_info "  $(plural "$galleries" "gallery post") skipped; galleries need Reddit API credentials (Reddit > Reddit API Setup)"
        [[ $failed -gt 0 ]] && log_info "  $(plural "$failed" download) failed"
        [[ $galleries -eq 0 && $failed -eq 0 ]] && log_info "  No image or video posts were found (text posts and links to other sites are not downloaded)"
        [[ -n "$sites" ]] && log_info "  Links to sites vmgr does not download from: $sites"
        $made_dir && rmdir "$output_dir" 2>/dev/null
        return 1
    fi

    log_success "Downloaded $(plural "$downloaded" item) from r/$subreddit"
    [[ $skipped -gt 0 ]] && log_info "Skipped $skipped (already existed)"
    [[ $before_all -gt 0 ]] && log_info "Skipped $before_all downloaded before (--again fetches them anyway)"
    [[ $galleries -gt 0 ]] && log_warning "Skipped $(plural "$galleries" "gallery post") — galleries need Reddit API credentials (Reddit > Reddit API Setup)"
    [[ -n "$sites" ]] && log_info "Not downloaded, links to other sites: $sites"
    [[ $failed -gt 0 ]] && log_warning "$(plural "$failed" download) failed"
    return 0
}

# ── Favourites ────────────────────────────────────────────────────────────────

reddit_favorites_list() { grep -v '^[[:space:]]*$' "$REDDIT_FAVORITES_FILE" 2>/dev/null; }

# Args: add|remove, then names separated by commas or spaces
reddit_favorites_edit() {
    local how="$1" names="$2" n tmp current
    tmp="$(mktemp "${REDDIT_FAVORITES_FILE}.XXXXXX")" || return 1
    current="$(reddit_favorites_list)"
    while IFS= read -r n; do
        [[ -z "$n" ]] && continue
        if [[ "$n" == !* ]]; then log_warning "Skipping \"${n#!}\": not a valid subreddit name"; continue; fi
        current="$(grep -vixF -- "$n" <<< "$current")"
        if [[ "$how" == add ]]; then current+=$'\n'"$n"; log_success "Added r/$n"; else log_success "Removed r/$n"; fi
    done < <(_reddit_split_names "$names")
    grep . <<< "$current" > "$tmp"
    mv -f -- "$tmp" "$REDDIT_FAVORITES_FILE"
}

# Get what is new in every favourite. Args: base folder, max per subreddit
reddit_update_favorites() {
    local base="${1:-$HOME/Pictures/reddit}" max="${2:-200}" names
    names="$(reddit_favorites_list | tr '\n' ' ')"
    if [[ -z "${names// /}" ]]; then
        log_error "No favourite subreddits yet. Add some with: vmgr reddit-favorites add EarthPorn,CityPorn"
        return 1
    fi
    REDDIT_STOP_AT_KNOWN=true
    download_subreddits_batch "$base" "$max" "$names" new
    local rc=$?
    REDDIT_STOP_AT_KNOWN=false
    return $rc
}

# Split a list of subreddits typed as "a, b c,r/d" into one cleaned name per line
# (duplicates dropped, order kept). Names that are not valid are printed with a
# leading "!" so the caller can report them.
_reddit_split_names() {
    local raw="$1" n seen=" "
    raw="${raw//,/ }"
    for n in $raw; do
        n="$(_reddit_normalize_name "$n")"
        if ! _reddit_valid_name "$n"; then printf '!%s\n' "$n"; continue; fi
        [[ "${seen,,}" == *" ${n,,} "* ]] && continue
        seen+="$n "
        printf '%s\n' "$n"
    done
}

# Download several subreddits in one run, each into its own folder under a base
# folder, then print a result line per subreddit.
# Args: $1 - base directory, $2 - max items per subreddit, $3 - names (comma/space separated),
#       $4 - sort (default hot), $5 - time window
download_subreddits_batch() {
    local base="$1" max="${2:-200}" names="$3" sort="${4:-hot}" window="$5"
    local list=() bad=() n
    while IFS= read -r n; do
        [[ -z "$n" ]] && continue
        if [[ "$n" == !* ]]; then bad+=("${n#!}"); else list+=("$n"); fi
    done < <(_reddit_split_names "$names")

    for n in "${bad[@]}"; do log_warning "Skipping \"${n}\": not a valid subreddit name"; done
    if (( ${#list[@]} == 0 )); then
        log_error "No valid subreddit names given"
        return 1
    fi

    local names_done=() status=() note=() before ok=0 i
    for (( i = 0; i < ${#list[@]}; i++ )); do
        n="${list[$i]}"
        log_info "[$(( i + 1 ))/${#list[@]}] r/$n"
        before="${STATS[files_downloaded]:-0}"
        if download_subreddit_images "$n" "$base/$n" "$max" "$sort" "$window"; then
            status+=(ok); note+=("$(( ${STATS[files_downloaded]:-0} - before )) downloaded"); ok=$(( ok + 1 ))
        else
            status+=(fail); note+=("nothing downloaded (see above)")
        fi
        names_done+=("$n")
        echo ""
    done

    if [[ "$(type -t ui_section)" == "function" ]]; then ui_section "Results"; fi
    for (( i = 0; i < ${#names_done[@]}; i++ )); do
        if [[ "${status[$i]}" == ok ]]; then
            printf '  %s%s%s %-24.24s %s%s%s\n' "${UI_OK:-}" "${SYMBOL_CHECK:-+}" "$COLOR_RESET" "r/${names_done[$i]}" "${UI_DIM:-}" "${note[$i]}" "$COLOR_RESET"
        else
            printf '  %s%s%s %-24.24s %s%s%s\n' "${UI_ERR:-}" "${SYMBOL_CROSS:-x}" "$COLOR_RESET" "r/${names_done[$i]}" "${UI_DIM:-}" "${note[$i]}" "$COLOR_RESET"
        fi
    done
    (( ok == ${#names_done[@]} ))
}

return 0
