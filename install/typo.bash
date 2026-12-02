# typo - Command auto-correction for bash
#
# Installation:
#   Add to ~/.bashrc:
#     source /path/to/typo/install/typo.bash
#
#   Or use:
#     eval "$(typo init bash)"
#
# Usage:
#   1. Type a wrong command, press <Esc><Esc> to fix before executing
#   2. After executing a failed command, press <Esc><Esc> to fix last command
#
# Example:
#   $ gut stattus<Esc><Esc>  ->  git status
#   $ gut stattus      ->  command not found
#   $ <Esc><Esc>       ->  git status

_typo_fix_command() {
    local cmd="${READLINE_LINE:-}"
    local stderr_file="${TYPO_STDERR_CACHE:-}"
    local fixed=""
    local last_exit_code="${TYPO_LAST_EXIT_CODE:-0}"
    local use_last_command=0
    local alias_context_file=""
    local alias_args=()

    # If buffer is empty, get last command from history.
    if [[ -z "$cmd" ]]; then
        use_last_command=1
        cmd=$(fc -ln -1 | sed 's/^[[:space:]]*//')
    fi

    [[ -z "$cmd" ]] && return

    _typo_write_alias_context "$cmd"
    if _typo_owns_alias_context && [[ -f "$TYPO_ALIAS_CONTEXT" ]]; then
        alias_context_file="$TYPO_ALIAS_CONTEXT"
        alias_args=(--alias-context "$alias_context_file")
    fi

    if [[ "$use_last_command" -eq 1 && -f "$stderr_file" && -s "$stderr_file" ]]; then
        fixed=$(typo fix --select "${alias_args[@]}" --exit-code "$last_exit_code" -s "$stderr_file" "$cmd" 2>/dev/null)
    elif [[ "$use_last_command" -eq 1 ]]; then
        fixed=$(typo fix --select "${alias_args[@]}" --exit-code "$last_exit_code" "$cmd" 2>/dev/null)
    else
        # Preview fixes for the current readline buffer should not be persisted.
        fixed=$(typo fix --select "${alias_args[@]}" --no-history "$cmd" 2>/dev/null)
    fi

    if [[ -n "$fixed" && "$fixed" != "$cmd" ]]; then
        READLINE_LINE="$fixed"
        READLINE_POINT=${#READLINE_LINE}
    fi
}

# Kept for compatibility; hooks compare against $$ directly to avoid a fork per command.
_typo_current_shell_id() {
    printf '%s\n' "$$"
}

_typo_owns_stderr_cache() {
    [[ -n "${TYPO_STDERR_CACHE:-}" && "${TYPO_STDERR_CACHE_OWNER:-}" == "$$" ]]
}

_typo_owns_alias_context() {
    [[ -n "${TYPO_ALIAS_CONTEXT:-}" && "${TYPO_ALIAS_CONTEXT_OWNER:-}" == "$$" ]]
}

_typo_owns_original_stderr_fd() {
    [[ -n "${TYPO_ORIG_STDERR_FD:-}" && "${TYPO_ORIG_STDERR_FD_OWNER:-}" == "$$" ]]
}

# Initialize stderr cache file and FIFO for this shell session.
_typo_init_stderr_cache() {
    local tmp_dir="${TMPDIR:-/tmp}"
    local shell_id
    local stderr_cache=""

    shell_id="$$"

    if [[ -n "${TYPO_STDERR_CACHE:-}" && "${TYPO_STDERR_CACHE_OWNER:-}" != "$shell_id" ]]; then
        unset TYPO_STDERR_CACHE
        unset TYPO_STDERR_CACHE_OWNER
    fi

    if _typo_owns_stderr_cache && [[ -f "$TYPO_STDERR_CACHE" && -w "$TYPO_STDERR_CACHE" ]]; then
        # Cache already exists, but we still need to ensure FIFO exists
        if [[ -z "${_TYPO_STDERR_FIFO:-}" ]]; then
            _TYPO_STDERR_FIFO="$TYPO_STDERR_CACHE.fifo"
            rm -f "$_TYPO_STDERR_FIFO"
            if ! mkfifo "$_TYPO_STDERR_FIFO"; then
                echo "typo debug: mkfifo $_TYPO_STDERR_FIFO failed (cache exists)" >&2
                unset _TYPO_STDERR_FIFO
            fi
        fi
        return 0
    fi

    unset TYPO_STDERR_CACHE
    unset TYPO_STDERR_CACHE_OWNER

    if command -v mktemp >/dev/null 2>&1; then
        stderr_cache=$(mktemp "$tmp_dir/typo-stderr-XXXXXX" 2>/dev/null)
    fi
    if [[ -z "$stderr_cache" ]]; then
        stderr_cache="$tmp_dir/typo-stderr-$$"
        : > "$stderr_cache" 2>/dev/null || return 1
    fi
    if [[ ! -f "$stderr_cache" || ! -w "$stderr_cache" ]]; then
        return 1
    fi

    TYPO_STDERR_CACHE="$stderr_cache"
    TYPO_STDERR_CACHE_OWNER="$shell_id"

    # Create a named pipe (FIFO) for reliable stderr capture in bash 4.x
    # This avoids the process substitution race condition issue
    if [[ -z "${_TYPO_STDERR_FIFO:-}" ]]; then
        _TYPO_STDERR_FIFO="$TYPO_STDERR_CACHE.fifo"
        # Remove any existing file with the same name (could be leftover or regular file)
        rm -f "$_TYPO_STDERR_FIFO"
        if ! mkfifo "$_TYPO_STDERR_FIFO"; then
            echo "typo debug: mkfifo $_TYPO_STDERR_FIFO failed" >&2
            unset _TYPO_STDERR_FIFO
        fi
    fi
}

# Initialize alias context file for this shell session.
_typo_init_alias_context() {
    local tmp_dir="${TMPDIR:-/tmp}"
    local shell_id
    local alias_context=""

    shell_id="$$"

    if [[ -n "${TYPO_ALIAS_CONTEXT:-}" && "${TYPO_ALIAS_CONTEXT_OWNER:-}" != "$shell_id" ]]; then
        unset TYPO_ALIAS_CONTEXT
        unset TYPO_ALIAS_CONTEXT_OWNER
    fi

    if _typo_owns_alias_context && [[ -f "$TYPO_ALIAS_CONTEXT" && -w "$TYPO_ALIAS_CONTEXT" ]]; then
        return 0
    fi

    unset TYPO_ALIAS_CONTEXT
    unset TYPO_ALIAS_CONTEXT_OWNER

    if command -v mktemp >/dev/null 2>&1; then
        alias_context=$(mktemp "$tmp_dir/typo-alias-XXXXXX" 2>/dev/null)
    fi
    if [[ -z "$alias_context" ]]; then
        alias_context="$tmp_dir/typo-alias-$$"
        : > "$alias_context" 2>/dev/null || return 1
    fi
    if [[ ! -f "$alias_context" || ! -w "$alias_context" ]]; then
        return 1
    fi

    TYPO_ALIAS_CONTEXT="$alias_context"
    TYPO_ALIAS_CONTEXT_OWNER="$shell_id"
}

# Remove stale caches older than one day.
_typo_cleanup_stale_caches() {
    local tmp_dir="${TMPDIR:-/tmp}"
    local file

    while IFS= read -r -d '' file; do
        [[ "$file" == "${TYPO_STDERR_CACHE:-}" ]] && continue
        rm -f -- "$file" 2>/dev/null
    done < <(find "$tmp_dir" -maxdepth 1 -type f -name 'typo-stderr-*' -mtime +1 -print0 2>/dev/null)

    while IFS= read -r -d '' file; do
        [[ "$file" == "${TYPO_ALIAS_CONTEXT:-}" ]] && continue
        rm -f -- "$file" 2>/dev/null
    done < <(find "$tmp_dir" -maxdepth 1 -type f -name 'typo-alias-*' -mtime +1 -print0 2>/dev/null)
}

_typo_simple_function_expansion() {
    local definition="$1"
    local body line expansion suffix
    local count=0

    body=$(printf '%s\n' "$definition" | sed '1d;$d' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d')
    while IFS= read -r line; do
        [[ -z "$line" || "$line" == "{" || "$line" == "}" ]] && continue
        expansion="$line"
        count=$((count + 1))
    done <<< "$body"

    [[ "$count" -eq 1 ]] || return 1
    expansion="${expansion%;}"
    suffix=' "$@"'
    if [[ "$expansion" == *"$suffix" ]]; then
        expansion="${expansion:0:${#expansion}-${#suffix}}"
    fi
    suffix=' $@'
    if [[ "$expansion" == *"$suffix" ]]; then
        expansion="${expansion:0:${#expansion}-${#suffix}}"
    fi
    [[ -n "$expansion" ]] || return 1
    case "$expansion" in
        *'|'*|*'&'*|*';'*|*'<'*|*'>'*|*'$'*|*'`'*|*'('*|*')'*|*'{'*|*'}'*|*'['*|*']'*)
            return 1
            ;;
    esac

    printf '%s\n' "$expansion"
}

_typo_is_command_separator() {
    case "$1" in
        '&&'|'||'|'__TYPO_AND__'|'__TYPO_OR__'|';'|'&'|\|)
            return 0
            ;;
    esac
    return 1
}

_typo_collect_command_words() {
    local raw="$1"
    local normalized token
    local -a tokens results
    local idx=0
    local expect_value=0

    normalized="$raw"
    normalized="${normalized//&&/ __TYPO_AND__ }"
    normalized="${normalized//||/ __TYPO_OR__ }"
    normalized="${normalized//;/ ; }"
    normalized="${normalized//|/ | }"
    normalized="${normalized//&/ & }"
    read -r -a tokens <<< "$normalized"

    while (( idx < ${#tokens[@]} )); do
        while (( idx < ${#tokens[@]} )) && _typo_is_command_separator "${tokens[$idx]}"; do
            idx=$((idx + 1))
        done
        (( idx >= ${#tokens[@]} )) && break

        while (( idx < ${#tokens[@]} )); do
            token="${tokens[$idx]}"
            if _typo_is_command_separator "$token"; then
                break
            fi

            case "$token" in
                builtin|nocorrect|noglob)
                    idx=$((idx + 1))
                    continue
                    ;;
                command)
                    idx=$((idx + 1))
                    while (( idx < ${#tokens[@]} )); do
                        token="${tokens[$idx]}"
                        [[ "$token" == "--" ]] && { idx=$((idx + 1)); break; }
                        [[ "$token" == -* ]] || break
                        idx=$((idx + 1))
                    done
                    continue
                    ;;
                env)
                    idx=$((idx + 1))
                    expect_value=0
                    while (( idx < ${#tokens[@]} )); do
                        token="${tokens[$idx]}"
                        if (( expect_value )); then
                            expect_value=0
                            idx=$((idx + 1))
                            continue
                        fi
                        [[ "$token" == "--" ]] && { idx=$((idx + 1)); break; }
                        case "$token" in
                            *=*|--debug|-v|--ignore-environment|-i|--null|-0)
                                idx=$((idx + 1))
                                continue
                                ;;
                            --argv0|--chdir|--default-signal|--ignore-signal|--block-signal|--signal|--unset|--split-string|-C|-S|-u)
                                expect_value=1
                                idx=$((idx + 1))
                                continue
                                ;;
                        esac
                        break
                    done
                    continue
                    ;;
                sudo)
                    idx=$((idx + 1))
                    expect_value=0
                    while (( idx < ${#tokens[@]} )); do
                        token="${tokens[$idx]}"
                        if (( expect_value )); then
                            expect_value=0
                            idx=$((idx + 1))
                            continue
                        fi
                        [[ "$token" == "--" ]] && { idx=$((idx + 1)); break; }
                        case "$token" in
                            --close-from=*|--group=*|--host=*|--other-user=*|--preserve-env=*|--prompt=*|--role=*|--user=*|--chdir=*)
                                idx=$((idx + 1))
                                continue
                                ;;
                            --askpass|--background|--non-interactive|--preserve-env|--remove-timestamp|--reset-timestamp|--set-home|--shell|--stdin|--validate|--login|-A|-b|-E|-e|-H|-i|-k|-K|-l|-n|-P|-s|-v)
                                idx=$((idx + 1))
                                continue
                                ;;
                            --close-from|--group|--host|--other-user|--prompt|--role|--user|--chdir|-C|-g|-h|-p|-R|-r|-T|-u)
                                expect_value=1
                                idx=$((idx + 1))
                                continue
                                ;;
                        esac
                        break
                    done
                    continue
                    ;;
                time)
                    idx=$((idx + 1))
                    while (( idx < ${#tokens[@]} )) && [[ "${tokens[$idx]}" == -p ]]; do
                        idx=$((idx + 1))
                    done
                    continue
                    ;;
            esac

            results+=("$token")
            break
        done

        while (( idx < ${#tokens[@]} )) && ! _typo_is_command_separator "${tokens[$idx]}"; do
            idx=$((idx + 1))
        done
    done

    printf '%s\n' "${results[@]}"
}

_typo_alias_expansion() {
    local name="$1"
    local alias_line expansion

    if declare -p BASH_ALIASES >/dev/null 2>&1; then
        expansion="${BASH_ALIASES[$name]:-}"
        [[ -n "$expansion" ]] || return 1
        printf '%s\n' "$expansion"
        return 0
    fi

    alias_line="$(alias "$name" 2>/dev/null)" || return 1
    expansion="${alias_line#*=}"
    if [[ "$expansion" == \'*\' ]]; then
        expansion="${expansion:1:${#expansion}-2}"
    fi
    [[ -n "$expansion" ]] || return 1
    printf '%s\n' "$expansion"
}

_typo_append_alias_context_entry() {
    local name="$1"
    local expansion="" definition="" first_token=""

    [[ -n "$name" ]] || return
    case " ${_TYPO_ALIAS_CONTEXT_SEEN:-} " in
        *" $name "*)
            return
            ;;
    esac
    _TYPO_ALIAS_CONTEXT_SEEN="${_TYPO_ALIAS_CONTEXT_SEEN:-} $name"

    if expansion="$(_typo_alias_expansion "$name")"; then
        printf 'bash\talias\t%s\t%s\n' "$name" "$expansion" >> "$TYPO_ALIAS_CONTEXT"
    elif declare -F "$name" >/dev/null 2>&1; then
        [[ "$name" != _typo_* ]] || return
        definition="$(declare -f "$name" 2>/dev/null)" || return
        expansion="$(_typo_simple_function_expansion "$definition")" || return
        [[ -n "$expansion" ]] || return
        printf 'bash\tfunction\t%s\t%s\n' "$name" "$expansion" >> "$TYPO_ALIAS_CONTEXT"
    else
        return
    fi

    read -r first_token _ <<< "$expansion"
    [[ -n "$first_token" ]] || return
    _typo_append_alias_context_entry "$first_token"
}

_typo_append_env_context() {
    local name
    while IFS= read -r name; do
        [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
        printf 'bash\tenv\t%s\t%s\n' "$name" "$name" >> "$TYPO_ALIAS_CONTEXT"
    done < <(compgen -e 2>/dev/null)
}

_typo_write_alias_context() {
    local raw="${1:-}"
    local name
    _TYPO_ALIAS_CONTEXT_SEEN=""

    _typo_init_alias_context || return
    : > "$TYPO_ALIAS_CONTEXT" 2>/dev/null || return

    while IFS= read -r name; do
        [[ -n "$name" ]] || continue
        _typo_append_alias_context_entry "$name"
    done < <(_typo_collect_command_words "$raw")

    _typo_append_env_context
}

# Find an available single-digit file descriptor for Bash 3.2 without overwriting descriptors opened by the user.
_typo_find_available_fd() {
    local fd=3

    while (( fd <= 9 )); do
        if ! (eval ": >&$fd") 2>/dev/null; then
            printf '%s\n' "$fd"
            return 0
        fi
        fd=$((fd + 1))
    done

    return 1
}

# Save the original stderr once to avoid chaining shell descriptors.
_typo_save_original_stderr() {
    local shell_id
    local available_fd

    shell_id="$$"

    if [[ -n "${TYPO_ORIG_STDERR_FD:-}" && "${TYPO_ORIG_STDERR_FD_OWNER:-}" != "$shell_id" ]]; then
        unset TYPO_ORIG_STDERR_FD
        unset TYPO_ORIG_STDERR_FD_OWNER
    fi

    if ! _typo_owns_original_stderr_fd; then
        available_fd="$(_typo_find_available_fd)" || return 1
        eval "exec ${available_fd}>&2" || return 1
        TYPO_ORIG_STDERR_FD="$available_fd"
        TYPO_ORIG_STDERR_FD_OWNER="$shell_id"
    fi
}

_typo_restore_stderr() {
    if _typo_owns_original_stderr_fd; then
        exec 2>&"$TYPO_ORIG_STDERR_FD"
    fi
}

_typo_preexec() {
    # A background command may still own the previous FIFO's write end. Retire
    # its names before starting a new capture; tee keeps its open descriptors,
    # so delayed output remains visible without contaminating the next cache.
    if [[ -n "${_TYPO_TEE_PID:-}" ]]; then
        if _typo_owns_stderr_cache; then
            rm -f -- "$TYPO_STDERR_CACHE" 2>/dev/null
        fi
        if [[ -n "${_TYPO_STDERR_FIFO:-}" ]]; then
            rm -f -- "$_TYPO_STDERR_FIFO" 2>/dev/null
        fi
        unset TYPO_STDERR_CACHE TYPO_STDERR_CACHE_OWNER _TYPO_STDERR_FIFO _TYPO_TEE_PID
    fi
    _typo_init_stderr_cache || return
    _typo_save_original_stderr || return
    : > "$TYPO_STDERR_CACHE"
    # Use named pipe (FIFO) for reliable stderr capture in bash 4.x.
    # Process substitution (>(...)) in bash 4.x has a known issue where the shell
    # waits for the tee process to complete before showing the next prompt.
    #
    # Our approach: use a named pipe with carefully ordered operations:
    # 1. Start tee reading from FIFO (it will block until FIFO is opened for write)
    # 2. Redirect stderr to FIFO (this unblocks tee)
    # 3. In precmd, close stderr->FIFO and allow a bounded drain before the prompt
    if [[ -n "${_TYPO_STDERR_FIFO:-}" && -p "${_TYPO_STDERR_FIFO:-}" ]]; then
        # Start tee in background, reading from FIFO
        tee "$TYPO_STDERR_CACHE" >&"$TYPO_ORIG_STDERR_FD" < "$_TYPO_STDERR_FIFO" &
        _TYPO_TEE_PID=$!
        # Now redirect stderr to the FIFO (this unblocks tee)
        exec 2> "$_TYPO_STDERR_FIFO"
    else
        # Fallback: direct redirect to cache file (no real-time stderr display)
        exec 2> "$TYPO_STDERR_CACHE"
    fi
}

# Called from PROMPT_COMMAND; capture previous command status and restore stderr.
_typo_precmd() {
    local status=$?
    local attempt=0
    TYPO_LAST_EXIT_CODE=$status

    # First restore stderr to original (closes write end of FIFO)
    # This sends EOF to tee, allowing it to terminate
    _typo_restore_stderr

    # Foreground output normally drains immediately. A background process can
    # retain stderr indefinitely, so never wait for it before showing a prompt.
    if [[ -n "${_TYPO_TEE_PID:-}" ]]; then
        while kill -0 "$_TYPO_TEE_PID" 2>/dev/null && (( attempt < 5 )); do
            sleep 0.01
            attempt=$((attempt + 1))
        done
        if ! kill -0 "$_TYPO_TEE_PID" 2>/dev/null; then
            wait "$_TYPO_TEE_PID" 2>/dev/null
            unset _TYPO_TEE_PID
        fi
    fi

    TYPO_READY_FOR_PREEXEC=1
    return "$status"
}

_typo_bashexit() {
    _typo_restore_stderr

    if _typo_owns_original_stderr_fd; then
        eval "exec ${TYPO_ORIG_STDERR_FD}>&-"
    fi
    unset TYPO_ORIG_STDERR_FD
    unset TYPO_ORIG_STDERR_FD_OWNER

    if _typo_owns_stderr_cache; then
        rm -f -- "$TYPO_STDERR_CACHE" 2>/dev/null
    fi
    unset TYPO_STDERR_CACHE
    unset TYPO_STDERR_CACHE_OWNER

    if _typo_owns_alias_context; then
        rm -f -- "$TYPO_ALIAS_CONTEXT" 2>/dev/null
    fi
    unset TYPO_ALIAS_CONTEXT
    unset TYPO_ALIAS_CONTEXT_OWNER

    # Clean up the named pipe
    if [[ -n "${_TYPO_STDERR_FIFO:-}" && -p "${_TYPO_STDERR_FIFO:-}" ]]; then
        rm -f -- "$_TYPO_STDERR_FIFO" 2>/dev/null
    fi
    unset _TYPO_STDERR_FIFO
}

_typo_bash_exit_trap() {
    local status=$?
    _typo_bashexit

    if [[ -n "${_TYPO_PREV_EXIT_TRAP:-}" ]]; then
        # Restore $? in both branches without triggering errexit on failure.
        if (exit "$status"); then
            eval -- "$_TYPO_PREV_EXIT_TRAP"
        else
            eval -- "$_TYPO_PREV_EXIT_TRAP"
        fi
    fi
    return "$status"
}

_typo_debug_trap() {
    # Guard against recursive DEBUG trap execution.
    if [[ "${_TYPO_DEBUG_ACTIVE:-0}" -eq 1 ]]; then
        return
    fi
    _TYPO_DEBUG_ACTIVE=1

    if [[ "${TYPO_READY_FOR_PREEXEC:-0}" -eq 1 ]]; then
        case "${BASH_COMMAND:-}" in
            _typo_*)
                ;;
            *)
                TYPO_READY_FOR_PREEXEC=0
                _typo_preexec
                ;;
        esac
    fi

    if [[ -n "${_TYPO_PREV_DEBUG_TRAP:-}" ]]; then
        eval -- "$_TYPO_PREV_DEBUG_TRAP"
    fi

    _TYPO_DEBUG_ACTIVE=0
}

_typo_install_precmd_hook() {
    if [[ -z "${PROMPT_COMMAND:-}" ]]; then
        PROMPT_COMMAND="_typo_precmd"
    elif [[ "$PROMPT_COMMAND" != *"_typo_precmd"* ]]; then
        PROMPT_COMMAND="_typo_precmd; $PROMPT_COMMAND"
    fi
}

_typo_install_debug_hook() {
    # Without functrace, Bash hides the caller's DEBUG trap inside functions.
    local current_debug_trap="${1:-}"
    if [[ "$current_debug_trap" == *"_typo_debug_trap"* ]]; then
        return
    fi

    _TYPO_PREV_DEBUG_TRAP=""
    if [[ "$current_debug_trap" =~ ^trap\ --\ \'(.*)\'\ DEBUG$ ]]; then
        # Decode the shell quoting emitted by trap -p without executing the body.
        eval "_TYPO_PREV_DEBUG_TRAP='${BASH_REMATCH[1]}'"
    fi

    trap '_typo_debug_trap' DEBUG
}

_typo_install_exit_hook() {
    local current_exit_trap

    current_exit_trap=$(trap -p EXIT)
    if [[ "$current_exit_trap" == *"_typo_bashexit"* || "$current_exit_trap" == *"_typo_bash_exit_trap"* ]]; then
        return
    fi

    _TYPO_PREV_EXIT_TRAP=""
    if [[ "$current_exit_trap" =~ ^trap\ --\ \'(.*)\'\ EXIT$ ]]; then
        # Decode the shell quoting emitted by trap -p without executing the body.
        eval "_TYPO_PREV_EXIT_TRAP='${BASH_REMATCH[1]}'"
    fi

    trap '_typo_bash_exit_trap' EXIT
}

_typo_install_fix_binding() {
    local bash_major="${BASH_VERSINFO[0]:-0}"
    local bind_x

    bind -r '\e\e' 2>/dev/null
    bind -r '\e\e[C' 2>/dev/null
    bind -r '\e\e[D' 2>/dev/null
    bind -r '\C-x\C-_' 2>/dev/null

    if (( bash_major >= 5 )); then
        # Bash 5.x handles a direct Esc+Esc binding more reliably and avoids
        # the macro indirection path leaking `_typo_fix_command` into execution.
        if bind -x '"\e\e":"_typo_fix_command"' 2>/dev/null; then
            bind_x="$(bind -X 2>/dev/null)"
            if [[ "$bind_x" == *'\e\e'*'_typo_fix_command'* ]]; then
                return
            fi
            bind -r '\e\e' 2>/dev/null
        fi
    fi

    # Bash 4.x is less reliable with a direct \e\e binding because readline
    # treats \e as the meta prefix. Some Windows Git Bash environments also
    # accept the direct bind command without reporting an active binding, so use
    # the same macro indirection fallback when runtime verification fails.
    bind 'set keyseq-timeout 50' 2>/dev/null
    bind -x '"\C-x\C-_":"_typo_fix_command"' 2>/dev/null
    bind '"\e\e":"\C-x\C-_"' 2>/dev/null
}

_typo_init_stderr_cache
_typo_init_alias_context
_typo_save_original_stderr
_typo_cleanup_stale_caches
_typo_install_precmd_hook
_typo_install_debug_hook "$(trap -p DEBUG)"
_typo_install_exit_hook
_typo_install_fix_binding

# Mark shell integration as loaded.
export TYPO_SHELL_INTEGRATION=1
