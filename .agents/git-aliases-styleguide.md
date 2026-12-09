# Git Aliases Style Guide

Standards for aliases in `chezmoi/dot_config/git/config`.

+ Use an ordinary Git alias for a single Git command.
+ Use `!f() { ...; }; f` only for multiple commands or default arguments.
+ Assume `!` aliases run under POSIX `/bin/sh`. Invoke Bash explicitly only
  when Bash features are required.
+ Quote arguments and use `--` before path arguments.
+ Validate inputs before changing refs or rewriting history.
