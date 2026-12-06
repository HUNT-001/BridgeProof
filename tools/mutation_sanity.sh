#!/usr/bin/env bash
# BridgeProof - bring-up sanity check: apply a few hand-written RTL mutants and
# confirm the Milestone 1 smoke TB detects them. NOT the Milestone 6 study
# (no catalogue, no classification rules beyond killed/survived/invalid).
# Usage: [ONLY="M05 M10"] tools/mutation_sanity.sh [SEED]
set -u
SEED=${1:-1}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=${WORK:-/tmp/bp_mut}
SRC="lint/waivers.vlt rtl/bridge_pkg.sv rtl/apb_decoder.sv rtl/axi_apb_bridge.sv dv/assertions/bridge_sva.sv dv/tb/apb_target_model.sv dv/tb/tb_top.sv"
Q="'"
declare -a MUT=(
 "M01|s/assign s_awready = !aw_full;/assign s_awready = !aw_full \&\& s_wvalid;/"
 "M05|s/cur_sel_q   <= grant_wr ? wr_sel : rd_sel;/cur_sel_q   <= grant_wr ? {wr_sel[0],wr_sel[1]} : rd_sel;/"
 "M06|s/wire wr_decerr = wr_ready_svc \&\& !wr_ok;/wire wr_decerr = 1${Q}b0;/"
 "M09|s/m_pstrb   = (apb_active \&\& cur_write_q) ? wstrb_q/m_pstrb   = (apb_active \&\& cur_write_q) ? 4${Q}hF/"
 "M10|s/m_penable = (state_q == APB_ACCESS);/m_penable = apb_active;/"
 "M13|s/wire apb_done = (state_q == APB_ACCESS) \&\& sel_pready;/wire apb_done = (state_q == APB_ACCESS);/"
 "M14|0,/rresp_q  <= sel_pslverr ? RESP_SLVERR : RESP_OKAY;/s//rresp_q  <= RESP_OKAY;/"
 "M15|s/bresp_q  <= sel_pslverr ? RESP_SLVERR : RESP_OKAY;/bresp_q  <= RESP_OKAY;/"
 "M17|s/if (b_hs) begin/if (s_bvalid) bresp_q <= bresp_q ^ 2${Q}b01;\n      if (b_hs) begin/"
 "M19|s/      bvalid_q  <= 1${Q}b0;\n      bresp_q   <= RESP_OKAY;/      bresp_q   <= RESP_OKAY;/"
 "M20|s/pref_write_q <= !cur_write_q;/pref_write_q <= 1${Q}b1;/"
 "M23|s/m_pprot   = !apb_active ? ${Q}0 : (cur_write_q ? awprot_q : arprot_q);/m_pprot   = 3${Q}b000;/"
)
printf "%-4s %-9s %s\n" ID RESULT "FIRST DETECTION"
for m in "${MUT[@]}"; do
  id=${m%%|*}; expr=${m#*|}
  if [[ -n ${ONLY:-} && " $ONLY " != *" $id "* ]]; then continue; fi
  rm -rf "$WORK" && mkdir -p "$WORK" && (cd "$ROOT" && cp -r rtl lint dv "$WORK"/)
  if [[ $id == M19 ]]; then
    python3 - "$WORK/rtl/axi_apb_bridge.sv" <<'PY'
import sys;p=sys.argv[1];s=open(p).read()
s=s.replace("      bvalid_q  <= 1'b0;\n      bresp_q   <= RESP_OKAY;","      bresp_q   <= RESP_OKAY;",1)
open(p,'w').write(s)
PY
  else
    sed -i "$expr" "$WORK/rtl/axi_apb_bridge.sv"
  fi
  if cmp -s "$ROOT/rtl/axi_apb_bridge.sv" "$WORK/rtl/axi_apb_bridge.sv"; then
    printf "%-4s %-9s %s\n" "$id" INVALID "mutation did not apply"; continue; fi
  if ! (cd "$WORK" && verilator --binary --timing --assert --timescale 1ns/1ps -Wno-fatal -Wno-lint -Wno-style \
        -CFLAGS -O0 -Mdir obj --top-module tb_top $SRC -o V >build.log 2>&1); then
    printf "%-4s %-9s %s\n" "$id" INVALID "compile failed"; continue; fi
  out=$(cd "$WORK" && timeout 300 ./obj/V +seed="$SEED" 2>&1); rc=$?
  first=$(grep -m1 -E "\[FAIL\]|Assertion failed" <<<"$out" | sed 's/^.*\(\[FAIL\]\|Assertion failed in \)/\1/' | cut -c1-100)
  if [[ $rc -ne 0 ]]; then printf "%-4s %-9s %s\n" "$id" KILLED "$first"
  else printf "%-4s %-9s %s\n" "$id" SURVIVED "-"; fi
done
