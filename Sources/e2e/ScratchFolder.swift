/// An empty folder on the worker that a run's project command gets as `TMPDIR`, deleted when the command ends.
///
/// Its name ends in the execute shell's process group, so the next run can tell a leftover from the folder of a command that
/// outlived its run. All words here work in sh, bash and zsh, also under `set -e`.
enum ScratchFolder {
    /// The worker shell words that delete leftovers and export `TMPDIR`, with a final slash as macOS sets it. They never fail; without a folder they say so on stderr
    /// and leave `TMPDIR` as it was.
    static func setUp(runID: String) -> String {
        [
            define(runID: runID, processGroup: "$$"),
            "if { mkdir -p -m 700 \"$e2e_locks\" && [ ! -L \"$e2e_locks\" ] && [ -O \"$e2e_locks\" ]; } 2>/dev/null",
            "then if [ -L \"$e2e_locks/tmp\" ]; then rm -f \"$e2e_locks/tmp\"; fi",
            "find \"$e2e_locks/tmp\" -mindepth 1 -maxdepth 1 2>/dev/null | while IFS= read -r e2e_old; do "
                + "case \"$e2e_old\" in \"$e2e_locks/tmp/\"?*) kill -s 0 -- -\"${e2e_old##*.}\" 2>/dev/null || e2e_remove \"$e2e_old\";; esac; done",
            "(umask 077; mkdir -p \"$e2e_tmp\") 2>/dev/null || :",
            "fi",
            "if [ -d \"$e2e_tmp\" ]; then export TMPDIR=\"$e2e_tmp/\"; else echo \"[e2e] could not create $e2e_tmp on the worker; TMPDIR is $TMPDIR\" >&2; fi",
        ].joined(separator: "; ")
    }

    /// The worker shell words, after `setUp` in the same shell, that delete the folder, or name it on stderr when it is kept.
    static func tearDown(keeping: Bool) -> String {
        "if [ ! -d \"$e2e_tmp\" ]; then :; "
            + (keeping ? "else echo \"[e2e] kept $e2e_tmp on the worker until the next run\" >&2; fi" : "else e2e_remove \"$e2e_tmp\"; fi")
    }

    /// The worker shell words that do what `tearDown` does, for a run whose execute shell with process group `$p` was killed.
    static func tearDownKilled(runID: String, keeping: Bool) -> String {
        "e2e_n=0; while kill -s 0 -- -\"$p\" 2>/dev/null && [ $e2e_n -lt 20 ]; do sleep 0.1; e2e_n=$((e2e_n+1)); done; "
            + define(runID: runID, processGroup: "$p") + "; " + tearDown(keeping: keeping)
    }

    /// Removal stays on the folder's file system, so a volume left mounted in it keeps its files. It makes folders, and only
    /// those, writable for a second attempt: a file may be a hard link to one outside. What remains is named on stderr.
    private static func define(runID: String, processGroup: String) -> String {
        "e2e_remove() { { rm -rfx \"$1\" || { find -x \"$1\" -type d -exec chmod u+rwx {} \\; ; rm -rfx \"$1\"; } || :; } 2>/dev/null; "
            + "if [ -e \"$1\" ]; then echo \"[e2e] could not delete $1 on the worker\" >&2; fi; }; "
            + "e2e_locks=\(WorkerLock.directory); e2e_tmp=\"$e2e_locks/tmp/\"\(SSHRsync.shellQuote(runID)).\(processGroup)"
    }
}
