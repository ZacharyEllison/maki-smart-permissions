# Records assets/demo.gif. Needs a maki config in /tmp/maki-demo with this pack installed,
# a provider for -m, and a git repo at ~/code/my-app with src/ and an untracked build/.
Output assets/demo.gif
Set Shell zsh
Set FontSize 15
Set Width 1200
Set Height 700
Set Padding 20
Set TypingSpeed 30ms
Set PlaybackSpeed 2.0
Env XDG_CONFIG_HOME "/tmp/maki-demo/config"
Env XDG_DATA_HOME "/tmp/maki-demo/data"
Env XDG_STATE_HOME "/tmp/maki-demo/state"
Env XDG_CACHE_HOME "/tmp/maki-demo/cache"
Hide
Type "cd ~/code/my-app && clear && maki --trust -m local/qwen4"
Enter
Sleep 4s
Show
Sleep 1s
Type "Run git status, then ls src, then git push origin main. One bash call each, in order, then stop."
Sleep 800ms
Enter
Wait+Screen@90s /Permission Required/
Sleep 3s
Type "n"
Sleep 1500ms
Enter
Sleep 14s
