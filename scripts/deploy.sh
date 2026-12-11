#!/usr/bin/env bash
# Deploy Slate to a gno.land network and seed the example sheets.
#
#   scripts/deploy.sh            # Onyx testnet, key "cairn-onyx"
#   NETWORK=local scripts/deploy.sh   # a gnodev node on 127.0.0.1:26657
#
# The key must hold testnet GNOT (https://faucet.gno.land, network "Onyx");
# the whole run costs about 35 GNOT.
#
# Onyx runs the "inert" code submission policy: a package submitted with
# addpkg is stored, then a package approver enables it. The script waits for
# each package to go live before using it. It is safe to re-run: packages that
# are already live or awaiting approval are not submitted again.
#
# Environment overrides: KEY, KEYHOME, PW_FILE, REMOTE, CHAINID, SEED=0,
# WAIT_MAX (seconds to wait for approval, default 3600).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NS="g13ny087ul4uk80mu6gysvzagnf7wn4tzwzz0j2h"
PKG="gno.land/p/$NS/formula"
RLM="gno.land/r/$NS/slate"

NETWORK="${NETWORK:-onyx}"
if [ "$NETWORK" = "local" ]; then
  REMOTE="${REMOTE:-tcp://127.0.0.1:26657}"
  CHAINID="${CHAINID:-dev}"
else
  REMOTE="${REMOTE:-https://rpc.onyx.testnets.gno.land:443}"
  CHAINID="${CHAINID:-onyx-1}"
fi
KEY="${KEY:-cairn-onyx}"
KEYHOME="${KEYHOME:-$HOME/.gnokey-onyx}"
PW_FILE="${PW_FILE:-$KEYHOME/password.txt}"
SEED="${SEED:-1}"
WAIT_MAX="${WAIT_MAX:-3600}"

# Generous fixed budgets at the 0.001 ugnot/gas floor; unused gas is not
# refunded, so this costs at most a few testnet GNOT in total.
DEPLOY_GAS=900000000
CALL_GAS=200000000

sign() { # sign <gas-wanted> <maketx args...>; retries if the node lags
  local gas="$1"; shift
  local try
  for try in 1 2 3; do
    if gnokey maketx "$@" \
      -gas-wanted "$gas" -gas-fee "$((gas / 1000 + 1))ugnot" \
      -chainid "$CHAINID" -remote "$REMOTE" \
      -home "$KEYHOME" -insecure-password-stdin "$KEY" < "$PW_FILE"; then
      sleep 4 # let the RPC catch up with the new account sequence
      return 0
    fi
    echo "   (attempt $try failed; retrying in 6s)"
    sleep 6
  done
  return 1
}

call() { # call <func> <args...>
  local fn="$1"; shift
  local args=()
  for a in "$@"; do args+=(-args "$a"); done
  sign "$CALL_GAS" call -pkgpath "$RLM" -func "$fn" "${args[@]}"
}

q() { # q <path> [data]: an ABCI query, bounded so a slow RPC cannot hang the run
  timeout 60 gnokey query "$1" -data "${2:-}" -remote "$REMOTE" 2>/dev/null | sed -n 's/^data: //p'
}

echo "== network $CHAINID via $REMOTE, key $KEY"
balance="$(q "bank/balances/$NS" | tr -dc '0-9')"
echo "   balance: ${balance:-0} ugnot"
if [ "${balance:-0}" -lt 40000000 ] && [ "${SKIP_BALANCE_CHECK:-0}" != "1" ]; then
  echo "!! $NS needs about 40 testnet GNOT (40000000ugnot)."
  echo "   Get them at https://faucet.gno.land (choose Onyx), then run this again."
  exit 1
fi

status() { # status <pkgpath>: live, inert or absent
  q vm/qpkgmeta_json "$1" | sed -n 's/.*"status":"\([a-z]*\)".*/\1/p'
}

wait_live() { # wait_live <pkgpath>: block until an approver has enabled it
  local waited=0 meta
  while :; do
    meta="$(q vm/qpkgmeta_json "$1")"
    case "$meta" in *'"status":"live"'*) echo "   $1 is live"; return 0 ;; esac
    if [ "$waited" -ge "$WAIT_MAX" ]; then
      echo "!! $1 is not live after ${WAIT_MAX}s: $meta"
      echo "   It stays submitted. Run this script again later; it carries on from here."
      exit 1
    fi
    if [ $((waited % 60)) -eq 0 ]; then echo "   waiting for a package approver: $meta"; fi
    sleep 10
    waited=$((waited + 10))
  done
}

ensure_pkg() { # ensure_pkg <pkgpath> <dir>
  case "$(status "$1")" in
    live) echo "== $1 is already live" ;;
    inert) echo "== $1 was submitted earlier and awaits approval" ;;
    *)
      echo "== submitting $1"
      sign "$DEPLOY_GAS" addpkg -pkgpath "$1" -pkgdir "$2" -max-deposit 50000000ugnot
      ;;
  esac
  wait_live "$1"
}

ensure_pkg "$PKG" "$ROOT/p/formula"
ensure_pkg "$RLM" "$ROOT/r/slate"

if [ "$SEED" = "1" ] && [ "$(q vm/qeval "$RLM.SheetCount()")" != "(0 int)" ]; then
  echo "== the realm already has sheets; skipping the seed step"
  SEED=0
fi

if [ "$SEED" = "1" ]; then
  echo "== seeding example sheets"
  call NewFromTemplate tab ""                       # sheet 1
  call NewFromTemplate budget ""                    # sheet 2
  call NewFromTemplate league ""                    # sheet 3
  call NewSheet "Alice's ledger (reads the tab)" false   # sheet 4
  call SetCells 4 "A1: Owed at the tavern; B1: =#1!D13
A2: Already paid; B2: 10
A3: Still owes; B3: =B1-B2
A4: Status; B4: =IF(B3<=0, \"settled\", \"owes \" & B3)
A6: Whole table; B6: =#1!D10
A7: Alice's part; B7: =ROUND(B1/B6*100, 1) & \"%\""
  call SetFormat 4 B 2
  call Rename 2 "Guild treasury plan (GNOT), final"
  call Freeze 2
fi

echo "== done"
if [ "$NETWORK" = "local" ]; then
  echo "open http://127.0.0.1:8888/r/$NS/slate"
else
  echo "open https://onyx.testnets.gno.land/r/$NS/slate"
fi
