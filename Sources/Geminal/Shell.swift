import Foundation

/// zsh integration. Geminal starts zsh with its own ZDOTDIR whose startup files load the user's own
/// files unchanged, then add hooks that report what is being typed. The user's dotfiles are never edited.
///
/// The shell writes to a FIFO, one message per line, fields split by \u{1f}:
///   L cursor pwd buffer         the line being edited (newlines in it become \u{1e})
///   F buffer                    the line was run
///   I histfile path aliases functions builtins   (lists split by \u{1e})
enum ShellIntegration {
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Geminal/zsh")

    /// Writes the startup files. Called at every launch so they match this build.
    static func install() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, text) in files {
            try? text.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    /// Environment that turns the integration on for one shell.
    static func environment(shell: String, fifo: String, base: [String: String]) -> [String: String] {
        guard (shell as NSString).lastPathComponent == "zsh" else { return [:] }
        return ["GEMINAL_USER_ZDOTDIR": base["ZDOTDIR"] ?? NSHomeDirectory(),
                "ZDOTDIR": directory.path,
                "GEMINAL_FIFO": fifo]
    }

    private static let files: [String: String] = [
        ".zshenv": #"""
        # Geminal: load the user's .zshenv, then keep Geminal's directory for the next startup files.
        _geminal_dir=$ZDOTDIR
        ZDOTDIR=${GEMINAL_USER_ZDOTDIR:-$HOME}
        [[ -r $ZDOTDIR/.zshenv ]] && source $ZDOTDIR/.zshenv
        GEMINAL_USER_ZDOTDIR=$ZDOTDIR
        ZDOTDIR=$_geminal_dir
        """#,
        ".zprofile": #"""
        _geminal_dir=$ZDOTDIR; ZDOTDIR=$GEMINAL_USER_ZDOTDIR
        [[ -r $ZDOTDIR/.zprofile ]] && source $ZDOTDIR/.zprofile
        ZDOTDIR=$_geminal_dir
        """#,
        ".zshrc": #"""
        _geminal_dir=$ZDOTDIR; ZDOTDIR=$GEMINAL_USER_ZDOTDIR
        # /etc/zshrc saw Geminal's directory; keep history in the user's usual file.
        [[ $HISTFILE == $_geminal_dir/* ]] && HISTFILE=$ZDOTDIR/.zsh_history
        [[ -r $ZDOTDIR/.zshrc ]] && source $ZDOTDIR/.zshrc
        ZDOTDIR=$_geminal_dir
        source $_geminal_dir/geminal.zsh
        """#,
        ".zlogin": #"""
        ZDOTDIR=$GEMINAL_USER_ZDOTDIR
        [[ -r $ZDOTDIR/.zlogin ]] && source $ZDOTDIR/.zlogin
        unset _geminal_dir
        """#,
        "geminal.zsh": #"""
        # Geminal shell integration: reports the line being typed, for autocomplete.
        [[ -o interactive && -n $GEMINAL_FIFO && -p $GEMINAL_FIFO ]] || return 0
        exec {_geminal_fd}>>$GEMINAL_FIFO || return 0
        typeset -g _geminal_us=$'\x1f' _geminal_rs=$'\x1e' _geminal_path=
        _geminal_send() { print -rn -u $_geminal_fd -- "$1"$'\n' 2>/dev/null }
        _geminal_line() { _geminal_send "L$_geminal_us$CURSOR$_geminal_us$PWD$_geminal_us${BUFFER//$'\n'/$_geminal_rs}" }
        _geminal_finish() { _geminal_send "F$_geminal_us${BUFFER//$'\n'/$_geminal_rs}" }
        _geminal_info() {
          [[ $PATH == $_geminal_path ]] && return
          _geminal_path=$PATH
          local rs=$_geminal_rs
          _geminal_send "I$_geminal_us$HISTFILE$_geminal_us$PATH$_geminal_us${(pj:$rs:)${(k)aliases}}$_geminal_us${(pj:$rs:)${${(k)functions}:#_*}}$_geminal_us${(pj:$rs:)${(k)builtins}}$_geminal_us${(pj.:.)fpath}"
        }
        autoload -Uz add-zle-hook-widget add-zsh-hook
        add-zle-hook-widget line-init _geminal_line
        add-zle-hook-widget line-pre-redraw _geminal_line
        add-zle-hook-widget line-finish _geminal_finish
        add-zsh-hook precmd _geminal_info
        _geminal_prompt() { _geminal_send "P$_geminal_us$PWD" }
        _geminal_exec() { _geminal_send "X$_geminal_us${1//$'\n'/ }" }
        add-zsh-hook precmd _geminal_prompt
        add-zsh-hook preexec _geminal_exec
        """#,
        "capture.zsh": #"""
        # Geminal: prints the completions zsh would offer for a line, one per line: "match<TAB>description".
        # usage: zsh -f capture.zsh <fpath, colon-separated> <dump file> <line>
        zmodload zsh/zpty || exit 1
        local cap_fpath=$1 cap_dump=$2 cap_line=$3
        zpty z zsh -f -i
        local line
        zpty -w z "fpath=( \${(s.:.)\$(<<<${(q)cap_fpath})} \$fpath ); source ${(q)0:A:h}/capture-inner.zsh ${(q)cap_dump}"
        repeat 8; do
          zpty -r z line
          [[ $line == geminal-ok* ]] && break
        done
        [[ $line == geminal-ok* ]] || exit 2
        zpty -w z "$cap_line"$'\t'
        integer tog=0
        while zpty -r z; do :; done | while IFS= read -r line; do
          if [[ $line == *$'\0\r' ]]; then
            (( tog++ )) && exit 0 || continue
          fi
          (( tog )) && print -r -- ${line%$'\r'}
        done
        """#,
        "capture-inner.zsh": #"""
        PROMPT= RPROMPT= PS2=
        unsetopt zle_bracketed_paste 2>/dev/null
        autoload -Uz compinit
        compinit -C -d $1
        bindkey '^M' undefined
        bindkey '^J' undefined
        bindkey '^I' complete-word
        _geminal_null() { echo -E - $'\0' }
        compprefuncs=( _geminal_null )
        comppostfuncs=( _geminal_null exit )
        zstyle ':completion:*' list-grouped false
        zstyle ':completion:*' insert-tab false
        zstyle ':completion:*' list-separator ''
        zstyle ':completion:*' verbose yes
        zmodload zsh/zutil
        compadd() {
          if [[ ${@[1,(i)(-|--)]} == *-(O|A|D)\ * ]]; then
            builtin compadd "$@"; return $?
          fi
          typeset -a __hits __dscr __tmp
          if (( $@[(I)-d] )); then
            __tmp=${@[$[${@[(i)-d]}+1]]}
            if [[ $__tmp == \(* ]]; then eval "__dscr=$__tmp"; else __dscr=( "${(@P)__tmp}" ); fi
          fi
          builtin compadd -A __hits -D __dscr "$@"
          setopt localoptions norcexpandparam extendedglob
          typeset -A apre hpre hsuf asuf
          zparseopts -E P:=apre p:=hpre S:=asuf s:=hsuf
          integer dirsuf=0
          if [[ -z $hsuf && "${${@//-default-/}% -# *}" == *-[[:alnum:]]#f* ]]; then dirsuf=1; fi
          [[ -n $__hits ]] || return
          local dsuf dscr
          for i in {1..$#__hits}; do
            (( dirsuf )) && [[ -d $__hits[$i] ]] && dsuf=/ || dsuf=
            (( $#__dscr >= $i )) && dscr="${${${__dscr[$i]}##$__hits[$i] #}##-- }" || dscr=
            echo -E - "$IPREFIX$apre$hpre$__hits[$i]$dsuf$hsuf$asuf"$'\t'"$dscr"
          done
        }
        echo geminal-ok
        """#,
    ]
}

/// The FIFO one shell writes to. Geminal holds it open for reading and writing,
/// so the shell never blocks on it.
final class ShellChannel {
    let path: String
    var onMessage: ((String) -> Void)?
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var pending = Data()

    init?(id: String) {
        path = NSTemporaryDirectory() + "geminal-\(getpid())-\(id.prefix(8)).fifo"
        unlink(path)
        guard mkfifo(path, 0o600) == 0 else { return nil }
        fd = open(path, O_RDWR | O_NONBLOCK)
        guard fd >= 0 else { unlink(path); return nil }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.drain() }
        source.resume()
        self.source = source
    }

    private func drain() {
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &buf, buf.count)
            guard n > 0 else { break }
            pending.append(contentsOf: buf[0..<n])
        }
        while let nl = pending.firstIndex(of: 10) {
            let line = pending[pending.startIndex..<nl]
            pending.removeSubrange(pending.startIndex...nl)
            onMessage?(String(decoding: line, as: UTF8.self))
        }
    }

    func close() {
        source?.cancel()
        source = nil
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        unlink(path)
    }
}
