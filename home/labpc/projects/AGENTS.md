# Working on labpc

You are an agent session on labpc, the owner's lab PC at Champalimaud (lab-owned, his alone): Windows 11 with Arch Linux in WSL2, where you run as `jaeho`. It is the lab's compute machine: the laptop stays his front end, and heavy work, the lab's data and long sessions run here, so they keep going while the laptop sleeps. He attaches over ssh (`ssh labpc-wsl`, port 2222) and may not be watching: say what you did and what he should check, in this session. The global rules (`~/.agents/AGENTS.md`) load here too; this file adds only what differs on this host. The machine's setup, its Windows changes and the way to run GPU jobs are in `~/projects/labpc` (jaehho/labpc) and its issues.

## The host

- He may be at the PC using Windows: his use comes first. Never restart Windows, run `wsl.exe --shutdown` or `--terminate`, or stop the WSL VM; each ends every session and job here. Those, and every change on the Windows side, are his: log one he asks for in jaehho/labpc#1 with its revert.
- Root inside WSL is `wsl.exe -u root`, reachable from here through Windows interop; like sudo, only he runs it. Stage root work in `~/<task>/` with the exact command for him.
- The GPU is an RTX 4060 Ti with 8 GB, shared with his Windows use. WSL's CUDA comes from the Windows driver through `/usr/lib/wsl/lib`: never install a Linux NVIDIA driver here (`nvidia`, `nvidia-utils`, `nvidia-open`), which would shadow it.
- There is no display of his here: test or screenshot a web app in a headless browser, as the `gui-testing` skill says.
