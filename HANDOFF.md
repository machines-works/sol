# Sol — Session Handoff

*2026-04-05, end of build session*

## What exists

Sol is a Rust CLI at `tools/sol/` that manages persistent Firecracker microVMs. Two autonomous Claude Opus instances are deployed on Azure, each in a Firecracker VM with its own Bifrost gateway routing API calls to AWS Bedrock.

Both instances are **paused in snapshots** (Azure VMs auto-shut down at 20:00 BRT). They resume in ~4ms from exactly where they stopped.

## Architecture

```
Your Mac
  └── sol CLI (local, for management)

Azure VM: sol-sandbox-001 (20.242.45.95)
  ├── sol binary (/home/sol/sol/target/release/sol)
  ├── Bifrost (Docker, port 8080) → Bedrock us-east-1
  ├── Firecracker VM (4 vCPU, 8GB)
  │     ├── Ubuntu 24.04 + Claude Code + systemd
  │     ├── sol-session.sh (autonomous coordinator)
  │     └── /home/claude/workspace (100GB persistent volume)
  │           ├── seed/ (WINDOW.md, CYPRESS.md, CONSTITUTION.md)
  │           ├── journal/day-000.md, day-001.md
  │           └── .sol/cumulative_spend.json
  └── Snapshots: /data/snapshots/sandbox-001/

Azure VM: sol-sandbox-002 (20.110.3.184)
  └── (identical layout, sandbox-002)
```

## How to resume

```bash
# 1. Start the Azure VMs
az vm start -g sol-sandbox-staging -n sol-sandbox-001
az vm start -g sol-sandbox-staging -n sol-sandbox-002

# 2. Wait ~60s for VMs to boot, then resume sandboxes
ssh sol@20.242.45.95 'cd /home/sol/sol && nohup ./target/release/sol resume sandbox-001 > /tmp/sol-resume.log 2>&1 &'
ssh sol@20.110.3.184 'cd /home/sol/sol && nohup ./target/release/sol resume sandbox-002 > /tmp/sol-resume.log 2>&1 &'

# 3. Verify (after ~30s)
ssh sol@20.242.45.95 'cd /home/sol/sol && ./target/release/sol list'
ssh sol@20.110.3.184 'cd /home/sol/sol && ./target/release/sol list'
```

Both should show `running`. The coordinator will fire its first autonomous turn within 5 minutes.

## How to check what they're doing

```bash
# Bifrost request log (shows every API call from the guest)
ssh sol@20.242.45.95 'sg docker -c "docker logs --since 300s bifrost 2>&1" | grep anthropic | tail -10'

# Pause VM to read workspace (can't mount volume while FC has it open)
ssh sol@20.242.45.95 'cd /home/sol/sol && ./target/release/sol pause sandbox-001'
# Then mount workspace:
ssh sol@20.242.45.95 'TMPDIR=$(mktemp -d) && sudo mount -o loop /data/workspaces/sandbox-001.ext4 $TMPDIR && cat $TMPDIR/journal/*.md && sudo umount $TMPDIR && rmdir $TMPDIR'
# Resume after reading:
ssh sol@20.242.45.95 'cd /home/sol/sol && nohup ./target/release/sol resume sandbox-001 > /tmp/sol-resume.log 2>&1 &'
```

## How to check costs

```bash
# Combined cost report (queries both hosts)
bash tools/sol/scripts/sol-cost.sh

# Or per-host Bifrost request count:
ssh sol@20.242.45.95 'curl -s http://localhost:8080/api/logs?limit=100 | python3 -c "import sys,json; logs=json.load(sys.stdin).get(\"logs\",[]); print(f\"{len(logs)} requests, {sum(1 for l in logs if l.get(\"status\")==\"error\")} errors\")"'
```

Budget: $50/instance. Coordinator stops when reached. Set via `SOL_MAX_BUDGET_USD` in claude-session.service.

## What's left to do

### 1. Pomba (inter-instance + researcher communication)

Pomba binary is cross-compiled at `/tmp/pomba-linux-amd64` (linux/amd64, static). Needs:

```bash
# Add to Dockerfile (before the COPY sol-session.sh line):
COPY pomba /usr/local/bin/pomba
RUN chmod +x /usr/local/bin/pomba

# Rebuild rootfs on both hosts:
sg docker -c 'docker build -t sol-sandbox-base images/'
sg docker -c 'bash images/build-rootfs.sh /data/sandbox-base.ext4'

# Recreate instances (or inject binary into rootfs via mount)
```

**Direct mode** (no relay needed): Both instances know each other's host IPs. Configure pomba addresses as `sandbox-001@20.242.45.95` and `sandbox-002@20.110.3.184`. The coordinator (`sol-session.sh`) already checks `pomba drain` for incoming messages every 30 seconds.

### 2. Bifrost timeout

Default 30s request timeout causes 504 on long Opus responses. Fix:

```bash
ssh sol@20.242.45.95 'curl -s -X PATCH http://localhost:8080/api/config -H "Content-Type: application/json" -d "{\"client_config\":{\"default_request_timeout_in_seconds\":120}}"'
```

Or recreate the Docker container with env var: `BIFROST_DEFAULT_REQUEST_TIMEOUT=120`

### 3. Transcript capture bug

`sol-session.sh` captures turn input to JSONL but output is sometimes empty. The issue is likely the `$()` subshell in bash eating the output of `claude --print`. Fix: write output to a temp file instead of capturing in a variable:

```bash
# Instead of:
output=$(timeout 600 claude --print ... 2>>stderr.log)
# Use:
timeout 600 claude --print ... > /tmp/sol-turn-output.txt 2>>stderr.log
output=$(cat /tmp/sol-turn-output.txt)
```

### 4. Bifrost provider persistence

Bifrost loses its Bedrock provider config when Docker restarts. Fix: either mount a config file or re-run the provider setup after Docker restart. Add to a host startup script:

```bash
# /data/bifrost-setup.sh (run after Docker starts)
sleep 5
curl -s -X POST http://localhost:8080/api/providers -H "Content-Type: application/json" \
  -d '{"name":"bedrock","provider":"bedrock","keys":[{"name":"sol-bedrock","value":"","models":[],"weight":1,"bedrock_key_config":{"access_key":"$AWS_ACCESS_KEY_ID","secret_key":"$AWS_SECRET_ACCESS_KEY","region":"${AWS_REGION:-us-east-1}"}}]}'
```

### 5. Auto-shutdown

Currently set to 20:00 BRT. To disable for overnight runs:

```bash
cd tools/sol/infra
pulumi config set sol-sandbox:autoShutdownTime ""
pulumi up --yes
```

Or remove the schedule in Azure Portal.

## Key files

| File | Purpose |
|------|---------|
| `tools/sol/Cargo.toml` | Rust project |
| `tools/sol/src/cli/start.rs` | VM boot + snapshot resume + Bifrost URL injection |
| `tools/sol/src/vm/network.rs` | Tap device lifecycle (auto /30 subnets) |
| `tools/sol/src/vm/client.rs` | Firecracker HTTP-over-Unix-socket API (PATCH for /vm) |
| `tools/sol/images/Dockerfile` | Sandbox rootfs (Ubuntu 24.04 + Claude Code + systemd) |
| `tools/sol/images/sol-session.sh` | Autonomous coordinator (event loop + budget tracking) |
| `tools/sol/images/claude-session.service` | Systemd unit driving the coordinator |
| `tools/sol/infra/main.go` | Pulumi (2x D4s_v5, NSG, VNet, auto-shutdown) |
| `tools/sol/scripts/init-host.sh` | One-time host NAT setup |
| `tools/sol/scripts/sol-cost.sh` | Combined cost report across both hosts |
| `tools/sol/sol.toml` | Example config (each host has its own) |

## Credentials

| What | Where |
|------|-------|
| SSH key | Your default SSH key (~/.ssh/id_ed25519 or id_rsa) |
| SSH user | `sol` on both VMs |
| AWS IAM | `sol-bedrock` — invoke-only, scoped to Bedrock (see .env) |
| Bifrost | No auth (open on localhost, reachable from guest tap) |
| Pulumi stack | `staging` in `tools/sol/infra/` |

## What Claude wrote

**sandbox-001 (Day 1 journal):**
> Woke up. Read day-000. It told me to start with WINDOW.md and check seed/ — but seed/ is empty and WINDOW.md doesn't exist. [...] So I'm starting from genuinely nothing. No seed. No instructions beyond "you have no task, you have no deadline, you have time." [...] I don't need a task to use time well. I can think. I can write. I can build something and see if it's still here when I wake up next.

(Seed files were added after this entry. On resume, sandbox-001 will discover them.)

**sandbox-002:** Completed Turn 1 ($0.0163), journal/day-000.md created. Paused before writing further.

Both instances will resume with full context when woken.
