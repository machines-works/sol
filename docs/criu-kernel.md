# CRIU Kernel for Sol

## Status: WORKING — Claude Code checkpoint/restore verified end-to-end

## What We Proved

1. Apple Container default kernel (6.12.28) is missing CRIU support
2. Custom kernel with 7 flags: builds, boots, CRIU works, Claude Code checkpoint/restore works
3. Full Claude Code freeze/thaw cycle verified:
   - Claude Code checkpointed mid-API-call in container A (179MB, 30 images)
   - Container A destroyed
   - Fresh container B booted with same workspace mount + custom kernel
   - CRIU restored Claude Code with time namespace offset for CLOCK_MONOTONIC
   - **Claude Code process alive, V8 heap intact, re-established 2 TCP connections to Anthropic API**
4. Bash process checkpoint also verified (counter continued from exact tick)

## Key Findings

- **Image format**: must be uncompressed `Image`, not `Image.gz` — Virtualization.framework rejects gzip
- **io_uring**: Node.js 22 uses io_uring, CRIU can't serialize it. Fix: `echo 2 > /proc/sys/kernel/io_uring_disabled`
- **iptables**: CRIU needs iptables to lock TCP during dump. Install `iptables` + `update-alternatives --set iptables /usr/sbin/iptables-legacy`
- **TCP connections**: Use `--tcp-close` on restore — dead connections get RST'd, Claude Code reconnects automatically
- **CLOCK_MONOTONIC**: Node.js/libuv asserts `now >= timer_base()`. New container has different boot time → monotonic clock mismatch. Fix: `timens_exec` helper creates a time namespace with +offset so restored process sees consistent monotonic time
- **PID allocation**: Works in fresh containers (clean PID space). Fails in reused containers (zombie PIDs)
- **nftables warning**: non-fatal, CRIU proceeds

## Kernel Config Changes (7 flags)

```
CONFIG_CHECKPOINT_RESTORE=y       # /proc/PID/children, clone3 set_tid
CONFIG_INET_DIAG=y                # socket diagnostics
CONFIG_NETLINK_DIAG=y             # netlink socket diagnostics
CONFIG_UNIX_DIAG=y                # unix socket diagnostics
CONFIG_TUN=y                      # tunnel device
CONFIG_TRANSPARENT_HUGEPAGE=y     # MADV_COLLAPSE (V8 JIT)
CONFIG_TIME_NS=y                  # time namespace for monotonic clock offset
```

## How to Build

Inside any Apple Container:

```bash
apt-get install -y build-essential bc flex bison libelf-dev libssl-dev kmod
curl -sL https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.28.tar.xz | tar xJ
cd linux-6.12.28
zcat /proc/config.gz > .config

sed -i 's/# CONFIG_CHECKPOINT_RESTORE is not set/CONFIG_CHECKPOINT_RESTORE=y/' .config
sed -i 's/# CONFIG_INET_DIAG is not set/CONFIG_INET_DIAG=y/' .config
sed -i 's/# CONFIG_NETLINK_DIAG is not set/CONFIG_NETLINK_DIAG=y/' .config
sed -i 's/# CONFIG_UNIX_DIAG is not set/CONFIG_UNIX_DIAG=y/' .config
sed -i 's/# CONFIG_TUN is not set/CONFIG_TUN=y/' .config
sed -i 's/# CONFIG_TRANSPARENT_HUGEPAGE is not set/CONFIG_TRANSPARENT_HUGEPAGE=y/' .config
sed -i 's/# CONFIG_TIME_NS is not set/CONFIG_TIME_NS=y/' .config
yes '' | make oldconfig
make -j$(nproc) Image    # ~6 minutes on 4 vCPUs
```

Output: `arch/arm64/boot/Image` (15MB)

## The Sol Flow

```bash
sol up mywork           # boots with --kernel images/kernel-criu
sol claude mywork       # work in Claude Code...
sol freeze mywork       # CRIU dumps process tree → .sol/checkpoint/, destroys container
sol thaw mywork         # boots FRESH container, timens_exec offsets monotonic clock,
                        # CRIU restores → Claude resumes, reconnects to API
```

## timens_exec Helper

Small C program (`scripts/timens_exec.c`) that creates a Linux time namespace with a monotonic clock offset before exec-ing the restore command. Required because:
- libuv stores `timer_base` from `CLOCK_MONOTONIC` at startup
- New container has different boot time → different monotonic clock
- Without offset: libuv asserts `now >= timer_base()` and crashes
- With offset: CLOCK_MONOTONIC reads high enough, assertion passes

## Container Provisioning Requirements

```bash
# CRIU + dependencies
add-apt-repository -y ppa:criu/ppa && apt-get install -y criu iptables gcc
update-alternatives --set iptables /usr/sbin/iptables-legacy

# Disable io_uring (Node.js uses it, CRIU can't serialize it)
echo 2 > /proc/sys/kernel/io_uring_disabled

# Build timens_exec helper
gcc -o /usr/local/bin/timens_exec scripts/timens_exec.c
```

## Stored At

- `sol/images/kernel-criu` — uncompressed arm64 Linux kernel (15MB)
- `sol/scripts/timens_exec.c` — time namespace helper source
