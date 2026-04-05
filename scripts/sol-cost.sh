#!/usr/bin/env bash
# sol-cost.sh — Query cost tracking on both sandbox hosts
#
# Sources: Bifrost request logs + coordinator cumulative_spend.json
# Usage: ./sol-cost.sh

set -euo pipefail

HOSTS=("20.242.45.95:sandbox-001" "20.110.3.184:sandbox-002")

echo "=== Sol Cost Report ($(date -u +%Y-%m-%dT%H:%M:%SZ)) ==="
echo

total_cost=0
total_reqs=0

for entry in "${HOSTS[@]}"; do
    IP="${entry%%:*}"
    NAME="${entry##*:}"

    echo "  ${NAME} (${IP})"

    # Query Bifrost request count
    bifrost=$(ssh -o ConnectTimeout=5 -o BatchMode=yes "sol@${IP}" \
        "curl -s 'http://localhost:8080/api/logs?limit=1000' 2>/dev/null | python3 -c \"
import sys, json
try:
    d = json.load(sys.stdin)
    logs = d.get('logs', [])
    ok = sum(1 for l in logs if l.get('status') != 'error')
    err = sum(1 for l in logs if l.get('status') == 'error')
    print(f'{ok} {err}')
except:
    print('0 0')
\"" 2>/dev/null) || bifrost="- -"

    ok_reqs=$(echo "$bifrost" | awk '{print $1}')
    err_reqs=$(echo "$bifrost" | awk '{print $2}')
    echo "    Bifrost: ${ok_reqs} OK / ${err_reqs} errors"
    total_reqs=$((total_reqs + ${ok_reqs:-0}))

    # Read coordinator spend file (try mounting workspace if paused, else skip)
    spend=$(ssh -o ConnectTimeout=5 -o BatchMode=yes "sol@${IP}" "
        # Try to read from a running VM's workspace via mount
        SPEND_FILE='/data/workspaces/${NAME}.ext4'
        if [ -f \"\$SPEND_FILE\" ]; then
            TMPDIR=\$(mktemp -d)
            sudo mount -o loop,ro \"\$SPEND_FILE\" \$TMPDIR 2>/dev/null || sudo mount -o loop \"\$SPEND_FILE\" \$TMPDIR 2>/dev/null
            if [ -f \$TMPDIR/.sol/cumulative_spend.json ]; then
                cat \$TMPDIR/.sol/cumulative_spend.json
            else
                echo '{}'
            fi
            sudo umount \$TMPDIR 2>/dev/null; rmdir \$TMPDIR
        else
            echo '{}'
        fi
    " 2>/dev/null) || spend="{}"

    if echo "$spend" | python3 -c "import sys,json; d=json.load(sys.stdin); d['input_tokens']" 2>/dev/null; then
        echo "$spend" | python3 -c "
import sys, json
d = json.load(sys.stdin)
inp = d.get('input_tokens', 0)
out = d.get('output_tokens', 0)
cost = d.get('estimated_cost_usd', 0)
updated = d.get('updated_at', 'never')
print(f'    Tokens: {inp:,} in / {out:,} out')
print(f'    Cost:   \${cost:.4f}')
print(f'    Updated: {updated}')
" 2>/dev/null
        this_cost=$(echo "$spend" | python3 -c "import sys,json; print(json.load(sys.stdin).get('estimated_cost_usd',0))" 2>/dev/null || echo 0)
        total_cost=$(python3 -c "print(${total_cost} + ${this_cost})" 2>/dev/null || echo "$total_cost")
    else
        echo "    Tokens: no data (instance may be running)"
    fi
    echo
done

echo "--- Combined ---"
echo "  Total requests: ${total_reqs}"
echo "  Total cost:     \$${total_cost}"
