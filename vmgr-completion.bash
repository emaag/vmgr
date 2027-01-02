#!/bin/bash
# Bash completion for Video Manager Ultimate
# Source this file or copy to /etc/bash_completion.d/

_vmgr_completion() {
    local cur prev opts base
    COMPREPLY=()
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]}"

    # Main commands
    local commands="help rename flatten cleanup duplicates similar covers new-movie movie-info movie-rename health gallery junk photos sort music music-plan rename-plan flatten-plan plan-apply auto subtitles workflow-new workflow-clean batch reddit catalog catalog-list catalog-search catalog-duplicates catalog-report catalog-export reddit-setup reddit-favorites reddit-update"

    # Special commands (prefixed with --)
    local special_commands="--organize --undo-organize --list-undo --empty-trash"

    # Options
    local options="
        --help -h
        --version -v
        --dry-run -d
        --verbose --include-online
        --quiet -q
        --interactive -i
        --model
        --format
        --language
        --gpu
        --parallel
        --no-optimize
        --edit
        --punctuation
        --no-punctuation
        --backend
        --prompt
        --sensitive
        --no-vad
        --batched
        --translate
        --lang-tag
        --no-tidy
        --speaker-diarization
        --no-split-lines
        --no-extract-audio
        --organize
        --organize-target
        --organize-search
        --pattern
        --dates
        --date-format
        --date-first
        --junk-ext
        --junk-partial
        --apply
        --look
        --stars
        --studios
        --cover-name
        --make-covers
        --fetch-covers
        --choose
        --subtitles
        --again
        --open
        --cover-position
        --cover-width
        --music-pattern
        --plan-file
        --no-hash
        --tasks
        --wait
        --attempts
        --music-dest
        --all-folders
        --with-videos-only
        --cover-case
        --show-present
        --cover-report
        --tidy
        --studios
        --undo-organize
        --list-undo
        --empty-trash
        --sort
        --time
        --all
        --min-size
        --max-size
        --newer
        --older
        --min-duration
        --max-duration
    "

    # Whisper models
    local models="tiny base small medium large large-v3 turbo auto"

    # Subtitle formats
    local formats="srt vtt txt json"

    # Language codes (common ones)
    local languages="auto en es fr de it pt ru ja zh ko ar"

    case "${prev}" in
        --model)
            COMPREPLY=( $(compgen -W "${models}" -- ${cur}) )
            return 0
            ;;
        --format)
            COMPREPLY=( $(compgen -W "${formats}" -- ${cur}) )
            return 0
            ;;
        --language)
            COMPREPLY=( $(compgen -W "${languages}" -- ${cur}) )
            return 0
            ;;
        --backend)
            COMPREPLY=( $(compgen -W "auto faster whisper" -- ${cur}) )
            return 0
            ;;
        --prompt)
            return 0
            ;;
        --parallel)
            COMPREPLY=( $(compgen -W "1 2 3 4 5 6 7 8" -- ${cur}) )
            return 0
            ;;
        --pattern)
            COMPREPLY=( $(compgen -W "bracket title-case snake_case strip-junk" -- ${cur}) )
            return 0
            ;;
        --date-format)
            COMPREPLY=( $(compgen -W "dd.mm.yyyy yy.mm.dd yyyy-mm-dd" -- ${cur}) )
            return 0
            ;;
        --sort)
            COMPREPLY=( $(compgen -W "hot new top rising controversial" -- ${cur}) )
            return 0
            ;;
        --time)
            COMPREPLY=( $(compgen -W "hour day week month year all" -- ${cur}) )
            return 0
            ;;
        reddit)
            # The next word is a subreddit name, or several joined by commas
            # (a,b,c): nothing to complete from the file system
            COMPREPLY=()
            return 0
            ;;
        --cover-report|--plan-file)
            COMPREPLY=( $(compgen -f -- ${cur}) )
            return 0
            ;;
        --organize-target|--organize-search|--music-dest)
            # After organize options, complete directories
            COMPREPLY=( $(compgen -d -- ${cur}) )
            return 0
            ;;
        plan-apply)
            COMPREPLY=( $(compgen -f -- ${cur}) )
            return 0
            ;;
        vmgr|video-manager-ultimate.sh|./video-manager-ultimate.sh)
            # First argument - offer commands and options
            COMPREPLY=( $(compgen -W "${commands} ${options}" -- ${cur}) )
            return 0
            ;;
        rename|flatten|cleanup|duplicates|similar|covers|junk|photos|sort|music|music-plan|rename-plan|flatten-plan|auto|subtitles|workflow-new|workflow-clean|catalog)
            # After a command, offer directory completion
            COMPREPLY=( $(compgen -d -- ${cur}) )
            return 0
            ;;
    esac

    # If current word starts with -, complete options
    if [[ ${cur} == -* ]]; then
        COMPREPLY=( $(compgen -W "${options}" -- ${cur}) )
        return 0
    fi

    # Check if we already have a command
    local has_command=0
    for word in "${COMP_WORDS[@]}"; do
        if [[ " ${commands} " =~ " ${word} " ]] || [[ " ${special_commands} " =~ " ${word} " ]]; then
            has_command=1
            break
        fi
    done

    if [[ ${has_command} -eq 1 ]]; then
        # We have a command, complete with directories (except for special commands that don't need directories)
        if [[ " ${special_commands} " =~ " ${prev} " ]] && [[ "${prev}" == "--list-undo" ]]; then
            # --list-undo doesn't take arguments
            COMPREPLY=()
        else
            COMPREPLY=( $(compgen -d -- ${cur}) )
        fi
    else
        # No command yet, offer commands and options
        COMPREPLY=( $(compgen -W "${commands} ${options}" -- ${cur}) )
    fi

    return 0
}

# Register completion
complete -F _vmgr_completion vmgr
complete -F _vmgr_completion video-manager-ultimate.sh
complete -F _vmgr_completion ./video-manager-ultimate.sh
