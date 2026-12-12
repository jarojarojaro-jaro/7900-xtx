#!/usr/bin/env python3
"""qbench.py: standardized OpenAI-API benchmark client for Qwen4-35B-A3B SC117 @450560.

Pure Python stdlib. Measures all JARO 13:45 axes in fixed order:
  1. Server load time (+ lazy-load 1-token trigger if /health reports loaded=false)
  2. Short prompts: 4 prompts from k207wall.py (code, tech, pl, json) x 300 tok at T=0.0 & T=0.7
     - TTFT, client decode t/s = (n-1)/(t_last - t_first) using usage.completion_tokens, server timings
     - Median across 4 prompts + decode power/energy (W, J/tok, t/s/W) from hwmon power1_average (0.2s)
  3. Mid/long prompts (T=0.0, cache_prompt=false):
     - 8K (long8k.txt, 16 tok) -> TTFT, prefill t/s
     - 32K (long32k.txt, 16 tok) -> TTFT, prefill t/s
     - 128K (long128k.txt, 128 tok) -> TTFT, prefill t/s, decode 128 tok t/s, decode power/energy
  4. Optional --fill-only mode (~440K prompt, 128 tok): TTFT, prefill, decode, energy, peak VRAM
  5. Peak VRAM from 0.2s sysfs sampler
  6. Correctness: T=0 MD5 of all 4 prompts vs ref.json (or 0-based first differing token)
"""

import argparse
import datetime
import glob
import hashlib
import json
import os
import re
import statistics
import sys
import threading
import time
import urllib.error
import urllib.request

TARGET_CTX = 450560

PROMPTS = [
    ("code", "Write a complete Python module implementing a thread-safe LRU cache with TTL expiry, type hints and pytest tests."),
    ("tech", "Explain how a B-tree index works in a relational database: node layout, search, insertion with splits, deletion."),
    ("pl", "Napisz opowiadanie (około 400 słów) o starym latarniku i sygnale z zatopionego okrętu."),
    ("json", "Return a JSON array of 15 fictional employees with fields id, name, email, department, salary, start_date."),
]

R1_EXPECTED_MD5 = {
    "code": "cda3ad022338d2a25ed7007210951a63",
    "tech": "87951089bf50d62cfaa846a7aee0f3a1",
    "pl": "53b9883b3db56f88ca6af9008434c3a6",
    "json": "77023eb5ad99cd1d98fa90ac8bb19ffa",
}


def find_power_sysfs():
    for pattern in (
        "/sys/class/drm/card0/device/hwmon/hwmon*/power1_average",
        "/sys/class/drm/card0/device/hwmon/hwmon*/power1_input",
    ):
        matches = sorted(glob.glob(pattern))
        if matches:
            return matches[0]
    return None


def read_int_file(path):
    if not path:
        return None
    try:
        with open(path, "r") as f:
            return int(f.read().strip())
    except (OSError, ValueError):
        return None


class TelemetrySampler:
    """0.2s background sampler of GPU VRAM (bytes) and hwmon power1_average (uW) on monotonic clock."""

    def __init__(self, log_path=None, interval_s=0.2):
        self.vram_path = "/sys/class/drm/card0/device/mem_info_vram_used"
        self.power_path = find_power_sysfs()
        self.log_path = log_path
        self.interval_s = interval_s
        self.samples = []  # list of (t_mono, vram_bytes, power_uw)
        self._lock = threading.Lock()
        self._stop = threading.Event()
        self._thread = None

    def start(self):
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    def stop(self):
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=2.0)

    def _run(self):
        fp = None
        if self.log_path:
            os.makedirs(os.path.dirname(os.path.abspath(self.log_path)), exist_ok=True)
            fp = open(self.log_path, "w", encoding="utf-8")
            fp.write("# epoch_s mono_s vram_bytes power_uw\n")
        try:
            while not self._stop.is_set():
                t_mono = time.monotonic()
                t_wall = time.time()
                vram = read_int_file(self.vram_path)
                pwr = read_int_file(self.power_path)
                with self._lock:
                    self.samples.append((t_mono, vram, pwr))
                if fp is not None:
                    fp.write(
                        f"{t_wall:.3f} {t_mono:.6f} "
                        f"{vram if vram is not None else -1} "
                        f"{pwr if pwr is not None else -1}\n"
                    )
                    fp.flush()
                self._stop.wait(self.interval_s)
        finally:
            if fp is not None:
                fp.close()

    def power_in_windows(self, windows):
        """Return power stats (W) across a list of (t_start, t_end) monotonic intervals."""
        with self._lock:
            snap = list(self.samples)
        vals_w = []
        fallback_used = False
        for t0, t1 in windows:
            if t0 is None or t1 is None or t1 < t0:
                continue
            win_vals = [p / 1e6 for (t, _, p) in snap if p is not None and t0 <= t <= t1]
            if not win_vals:
                # If decode window was < 0.2s, pick nearest sample within 0.25s of midpoint
                mid = 0.5 * (t0 + t1)
                best = None
                best_dt = 0.25
                for (t, _, p) in snap:
                    if p is None:
                        continue
                    dt = abs(t - mid)
                    if dt < best_dt:
                        best_dt = dt
                        best = p / 1e6
                if best is not None:
                    win_vals = [best]
                    fallback_used = True
            vals_w.extend(win_vals)
        if not vals_w:
            return None
        return {
            "samples": len(vals_w),
            "avg_w": round(sum(vals_w) / len(vals_w), 2),
            "min_w": round(min(vals_w), 2),
            "max_w": round(max(vals_w), 2),
            "nearest_fallback": fallback_used,
            "sysfs": self.power_path,
        }

    def peak_vram(self):
        with self._lock:
            vals = [v for (_, v, _) in self.samples if v is not None]
        if not vals:
            return None
        peak = max(vals)
        return {
            "samples": len(vals),
            "peak_bytes": peak,
            "peak_mib": peak // (1024 * 1024),
            "peak_gib": round(peak / (1024 ** 3), 2),
        }


def compute_energy_metrics(pwr_stats, client_tps, srv_tps):
    if not pwr_stats or not pwr_stats.get("avg_w") or pwr_stats["avg_w"] <= 0:
        return None
    avg_w = pwr_stats["avg_w"]
    out = dict(pwr_stats)
    if client_tps and client_tps > 0:
        out["client_j_per_tok"] = round(avg_w / client_tps, 4)
        out["client_tps_per_w"] = round(client_tps / avg_w, 4)
    else:
        out["client_j_per_tok"] = None
        out["client_tps_per_w"] = None
    if srv_tps and srv_tps > 0:
        out["srv_j_per_tok"] = round(avg_w / srv_tps, 4)
        out["srv_tps_per_w"] = round(srv_tps / avg_w, 4)
    else:
        out["srv_j_per_tok"] = None
        out["srv_tps_per_w"] = None
    return out


def http_get_json(url, timeout=5.0):
    req = urllib.request.Request(url, method="GET")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        body = r.read().decode("utf-8", errors="replace")
        return r.status, json.loads(body) if body.strip() else {}


def http_post_json(url, payload, timeout=300.0):
    data = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, timeout=timeout) as r:
        body = r.read().decode("utf-8", errors="replace")
        return r.status, json.loads(body) if body.strip() else {}


def pid_alive(pid):
    if not pid or pid <= 0:
        return True
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def read_vram_bytes():
    return read_int_file("/sys/class/drm/card0/device/mem_info_vram_used")


def wait_for_server(base_url, server_pid, start_ts, load_timeout):
    deadline = time.time() + load_timeout
    health_data = None
    ready = False
    while time.time() < deadline:
        if not pid_alive(server_pid):
            raise RuntimeError(f"Server PID {server_pid} exited before becoming healthy")
        try:
            st, data = http_get_json(f"{base_url}/health", timeout=2.0)
            if st == 200:
                health_data = data
                ready = True
                break
        except Exception:
            try:
                st, data = http_get_json(f"{base_url}/v1/models", timeout=2.0)
                if st == 200:
                    health_data = data
                    ready = True
                    break
            except Exception:
                pass
        time.sleep(0.5)

    if not ready:
        raise TimeoutError(f"Server at {base_url} did not become ready within {load_timeout}s")

    lazy_loaded = False
    if isinstance(health_data, dict) and health_data.get("loaded") is False:
        lazy_loaded = True
        payload = {
            "messages": [{"role": "user", "content": "Hi"}],
            "max_tokens": 1,
            "temperature": 0.0,
            "stream": False,
            "chat_template_kwargs": {"enable_thinking": False},
        }
        http_post_json(f"{base_url}/v1/chat/completions", payload, timeout=load_timeout)

    load_s = time.time() - start_ts
    time.sleep(0.5)
    vram_after_load = read_vram_bytes()
    return load_s, lazy_loaded, vram_after_load


def inspect_server(base_url, requested_ctx, engine_hint):
    actual_ctx = None
    detected_engine = engine_hint
    server_meta = {}
    try:
        _, props = http_get_json(f"{base_url}/props", timeout=3.0)
        if isinstance(props, dict):
            server_meta["props"] = props
            dgs = props.get("default_generation_settings") or {}
            if isinstance(dgs.get("n_ctx"), int):
                actual_ctx = dgs["n_ctx"]
            elif isinstance(props.get("n_ctx"), int):
                actual_ctx = props["n_ctx"]
            if not detected_engine and props.get("build_info"):
                detected_engine = f"llama.cpp ({props['build_info']})"
    except Exception:
        pass

    try:
        _, models = http_get_json(f"{base_url}/v1/models", timeout=3.0)
        if isinstance(models, dict):
            server_meta["models"] = models
            items = models.get("data") or []
            if items and isinstance(items[0], dict):
                meta = items[0].get("meta") or {}
                if actual_ctx is None and isinstance(meta.get("n_ctx"), int):
                    actual_ctx = meta["n_ctx"]
                if not detected_engine:
                    owner = items[0].get("owned_by")
                    if owner:
                        detected_engine = owner
    except Exception:
        pass

    if actual_ctx is None:
        actual_ctx = requested_ctx
    if not detected_engine:
        detected_engine = "unknown"
    return actual_ctx, detected_engine, server_meta


def stream_chat(base_url, prompt, max_tokens, temp, seed=1, cache_prompt=None, timeout=600.0, sampler=None):
    body = {
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": max_tokens,
        "temperature": temp,
        "stream": True,
        "seed": seed,
        "chat_template_kwargs": {"enable_thinking": False},
        "stream_options": {"include_usage": True},
    }
    if cache_prompt is not None:
        body["cache_prompt"] = cache_prompt

    data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(
        f"{base_url}/v1/chat/completions",
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )

    t0 = time.monotonic()
    tf = None
    tl = None
    chunks = 0
    usage = None
    timings = None
    finish_reason = None
    parts = []

    with urllib.request.urlopen(req, timeout=timeout) as r:
        for raw_line in r:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            payload = line[5:].strip()
            if not payload or payload == "[DONE]":
                continue
            d = json.loads(payload)
            if isinstance(d.get("usage"), dict):
                usage = d["usage"]
            if isinstance(d.get("timings"), dict):
                timings = d["timings"]
            ch = d.get("choices") or []
            if ch:
                c0 = ch[0]
                if c0.get("finish_reason") is not None:
                    finish_reason = c0["finish_reason"]
                dl = c0.get("delta") or {}
                piece = (dl.get("reasoning_content") or "") + (dl.get("content") or "")
                if piece:
                    now = time.monotonic()
                    if tf is None:
                        tf = now
                    tl = now
                    chunks += 1
                    parts.append(piece)

    t_end = time.monotonic()
    text = "".join(parts)
    md5 = hashlib.md5(text.encode("utf-8")).hexdigest()

    usage_comp = usage.get("completion_tokens") if isinstance(usage, dict) else None
    usage_prompt = usage.get("prompt_tokens") if isinstance(usage, dict) else None
    usage_present = usage_comp is not None
    n_tok = usage_comp if usage_present else chunks

    ttft_s = (tf - t0) if tf is not None else (t_end - t0)
    decode_span_s = (tl - tf) if (tf is not None and tl is not None) else 0.0
    client_decode_tps = ((n_tok - 1) / decode_span_s) if (decode_span_s > 0 and n_tok > 1) else 0.0
    client_prefill_tps = (usage_prompt / ttft_s) if (usage_prompt and ttft_s > 0) else None

    srv_decode_tps = timings.get("predicted_per_second") if isinstance(timings, dict) else None
    srv_prefill_tps = timings.get("prompt_per_second") if isinstance(timings, dict) else None

    decode_energy = None
    prefill_power = None
    if sampler is not None:
        if tf is not None and tl is not None and tl >= tf:
            pwr_dec = sampler.power_in_windows([(tf, tl)])
            decode_energy = compute_energy_metrics(pwr_dec, client_decode_tps, srv_decode_tps)
        if tf is not None and tf > t0:
            prefill_power = sampler.power_in_windows([(t0, tf)])

    res = {
        "prompt_tokens": usage_prompt,
        "completion_tokens": n_tok,
        "usage_present": usage_present,
        "chunks": chunks,
        "finish_reason": finish_reason,
        "ttft_ms": round(ttft_s * 1000.0, 2),
        "wall_s": round(t_end - t0, 3),
        "decode_span_ms": round(decode_span_s * 1000.0, 2),
        "client_decode_tps": round(client_decode_tps, 2),
        "client_prefill_tps": round(client_prefill_tps, 2) if client_prefill_tps is not None else None,
        "srv_decode_tps": round(srv_decode_tps, 2) if srv_decode_tps is not None else None,
        "srv_prefill_tps": round(srv_prefill_tps, 2) if srv_prefill_tps is not None else None,
        "decode_energy": decode_energy,
        "prefill_power": prefill_power,
        "timings": timings,
        "md5": md5,
        "text": text,
    }
    return res, (tf, tl)


def tokenize_via_server(base_url, text):
    try:
        st, d = http_post_json(f"{base_url}/tokenize", {"content": text, "add_special": False}, timeout=15.0)
        if st == 200 and isinstance(d.get("tokens"), list):
            return d["tokens"]
    except Exception:
        pass
    return None


def first_token_diff(base_url, ref_text, got_text, ref_tokens=None):
    if ref_text == got_text:
        return None
    rt = ref_tokens if ref_tokens is not None else tokenize_via_server(base_url, ref_text)
    gt = tokenize_via_server(base_url, got_text)
    if rt is not None and gt is not None:
        limit = min(len(rt), len(gt))
        idx = limit
        for i in range(limit):
            if rt[i] != gt[i]:
                idx = i
                break
        return {
            "first_diff_token": idx,
            "method": "server_tokenize",
            "ref_len": len(rt),
            "got_len": len(gt),
            "ref_tok": rt[idx] if idx < len(rt) else None,
            "got_tok": gt[idx] if idx < len(gt) else None,
            "ref_preview": ref_text[:160],
            "got_preview": got_text[:160],
        }
    r_parts = re.findall(r"\S+|\s+", ref_text)
    g_parts = re.findall(r"\S+|\s+", got_text)
    limit = min(len(r_parts), len(g_parts))
    idx = limit
    for i in range(limit):
        if r_parts[i] != g_parts[i]:
            idx = i
            break
    return {
        "first_diff_token": idx,
        "method": "regex_fallback",
        "ref_len": len(r_parts),
        "got_len": len(g_parts),
        "ref_tok": r_parts[idx] if idx < len(r_parts) else None,
        "got_tok": g_parts[idx] if idx < len(g_parts) else None,
        "ref_preview": ref_text[:160],
        "got_preview": got_text[:160],
    }


def parse_vram_log(path):
    if not path or not os.path.exists(path):
        return None
    peak = 0
    samples = 0
    with open(path, "r") as f:
        for line in f:
            if line.startswith("#"):
                continue
            parts = line.strip().split()
            if len(parts) >= 2:
                try:
                    val = int(parts[1])
                    if val > peak:
                        peak = val
                    samples += 1
                except ValueError:
                    pass
    if samples == 0:
        return None
    return {
        "samples": samples,
        "peak_bytes": peak,
        "peak_mib": peak // (1024 * 1024),
        "peak_gib": round(peak / (1024 ** 3), 2),
    }


def merge_vram_stats(a, b):
    if a and b:
        return a if a["peak_bytes"] >= b["peak_bytes"] else b
    return a or b


def fmt_tps(client_v, srv_v):
    if client_v is None:
        return "niezmierzone"
    if srv_v is not None:
        return f"{client_v:.1f} (srv {srv_v:.1f})"
    return f"{client_v:.1f}"


def fmt_ttft(ms):
    if ms is None:
        return "-"
    if ms >= 1000.0:
        return f"{ms / 1000.0:.2f}s"
    return f"{ms:.0f}ms"


def fmt_energy(e):
    if not e or e.get("avg_w") is None:
        return "niezmierzone"
    j = e.get("client_j_per_tok")
    tw = e.get("client_tps_per_w")
    if j is not None and tw is not None:
        return f"{e['avg_w']:.0f}W ({j:.2f}J/t, {tw:.2f}t/s/W)"
    return f"{e['avg_w']:.0f}W"


def run_prompt_file(base_url, label, path, max_tokens, timeout, sampler):
    with open(path, "r", encoding="utf-8") as f:
        txt = f.read()
    res, _ = stream_chat(
        base_url, txt, max_tokens=max_tokens, temp=0.0, seed=1, cache_prompt=False, timeout=timeout, sampler=sampler
    )
    e_str = ""
    if res.get("decode_energy"):
        e_str = f" pwr={fmt_energy(res['decode_energy'])}"
    print(
        f"{label}: prompt_tok={res['prompt_tokens']} comp_tok={res['completion_tokens']} "
        f"wall={res['wall_s']:.2f}s ttft={res['ttft_ms']:.0f}ms "
        f"prefill={fmt_tps(res['client_prefill_tps'], res['srv_prefill_tps'])} t/s "
        f"decode={fmt_tps(res['client_decode_tps'], res['srv_decode_tps'])} t/s{e_str} "
        f"md5={res['md5']}",
        flush=True,
    )
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arm", required=True)
    ap.add_argument("--engine", default="")
    ap.add_argument("--port", type=int, default=18796)
    ap.add_argument("--ctx", type=int, default=TARGET_CTX)
    ap.add_argument("--server-pid", type=int, default=0)
    ap.add_argument("--start-ts", type=float, default=time.time())
    ap.add_argument("--base-vram-bytes", type=int, default=0)
    ap.add_argument("--load-timeout", type=float, default=300.0)
    ap.add_argument("--prompt-8k", default="")
    ap.add_argument("--prompt-32k", default="")
    ap.add_argument("--long-prompt", default="")
    ap.add_argument("--skip-mid", action="store_true")
    ap.add_argument("--skip-long", action="store_true")
    ap.add_argument("--fill-only", default="")
    ap.add_argument("--fill-timeout", type=float, default=820.0)
    ap.add_argument("--ref", default="")
    ap.add_argument("--save-ref", action="store_true")
    ap.add_argument("--vram-log", default="")
    ap.add_argument("--telemetry-log", default="")
    ap.add_argument("--server-log", default="")
    ap.add_argument("--out-json", required=True)
    ap.add_argument("--cmd-str", default="")
    args = ap.parse_args()

    if args.port in (8080, 18797):
        raise SystemExit(f"FORBIDDEN PORT {args.port}")

    sampler = TelemetrySampler(log_path=args.telemetry_log or None, interval_s=0.2)
    sampler.start()
    try:
        run_bench(args, sampler)
    finally:
        sampler.stop()


def run_bench(args, sampler):
    base_url = f"http://127.0.0.1:{args.port}"
    load_s, lazy_loaded, vram_after_load = wait_for_server(
        base_url, args.server_pid, args.start_ts, args.load_timeout
    )
    actual_ctx, detected_engine, server_meta = inspect_server(base_url, args.ctx, args.engine)

    ctx_short = actual_ctx < TARGET_CTX
    ctx_label = f"ctx {actual_ctx} < 450 560" if ctx_short else str(actual_ctx)

    print(
        f"LOAD {args.arm} ({detected_engine}): {load_s:.2f}s (lazy={lazy_loaded}), "
        f"ctx={ctx_label}, VRAM base {args.base_vram_bytes >> 20} MiB -> after load "
        f"{(vram_after_load >> 20) if vram_after_load else -1} MiB, power_sysfs={sampler.power_path}",
        flush=True,
    )

    if args.fill_only:
        if not os.path.exists(args.fill_only):
            raise FileNotFoundError(f"Fill prompt not found: {args.fill_only}")
        fill_res = run_prompt_file(
            base_url, f"FILL {args.arm}", args.fill_only, max_tokens=128, timeout=args.fill_timeout, sampler=sampler
        )
        time.sleep(0.3)
        vram_stats = merge_vram_stats(parse_vram_log(args.vram_log), sampler.peak_vram())
        vram_str = f"{vram_stats['peak_mib']} MiB ({vram_stats['peak_gib']:.2f} GiB)" if vram_stats else "niezmierzone"
        summary = (
            f"QBENCH_FILL {args.arm} | {detected_engine} | {ctx_label} | "
            f"tok {fill_res['prompt_tokens']} | TTFT {fmt_ttft(fill_res['ttft_ms'])} | "
            f"PF {fmt_tps(fill_res['client_prefill_tps'], fill_res['srv_prefill_tps'])} t/s | "
            f"DEC128 {fmt_tps(fill_res['client_decode_tps'], fill_res['srv_decode_tps'])} t/s | "
            f"PWR {fmt_energy(fill_res.get('decode_energy'))} | VRAM {vram_str}"
        )
        out_doc = {
            "mode": "fill",
            "timestamp": datetime.datetime.now().isoformat(timespec="seconds"),
            "arm": args.arm,
            "engine": detected_engine,
            "requested_ctx": args.ctx,
            "actual_ctx": actual_ctx,
            "ctx_below_target": ctx_short,
            "server_cmd": args.cmd_str,
            "server_log": args.server_log,
            "vram_log": args.vram_log,
            "telemetry_log": args.telemetry_log,
            "load_s": round(load_s, 3),
            "lazy_loaded": lazy_loaded,
            "vram_base_mib": args.base_vram_bytes >> 20,
            "vram_after_load_mib": (vram_after_load >> 20) if vram_after_load is not None else None,
            "vram_peak": vram_stats,
            "fill": fill_res,
            "summary_line": summary,
        }
        os.makedirs(os.path.dirname(os.path.abspath(args.out_json)), exist_ok=True)
        with open(args.out_json, "w", encoding="utf-8") as f:
            json.dump(out_doc, f, ensure_ascii=False, indent=2)
        print(f"JSON {args.out_json}", flush=True)
        print(summary, flush=True)
        return

    short_results = {}
    all_short_windows = []
    all_short_client_tps = []
    all_short_srv_tps = []
    for temp in (0.0, 0.7):
        tkey = str(temp)
        short_results[tkey] = {"prompts": {}}
        client_vals = []
        srv_vals = []
        ttft_vals = []
        temp_windows = []
        for pname, prompt in PROMPTS:
            res, win = stream_chat(
                base_url, prompt, max_tokens=300, temp=temp, seed=1, timeout=300.0, sampler=sampler
            )
            short_results[tkey]["prompts"][pname] = res
            client_vals.append(res["client_decode_tps"])
            all_short_client_tps.append(res["client_decode_tps"])
            ttft_vals.append(res["ttft_ms"])
            if win[0] is not None and win[1] is not None:
                temp_windows.append(win)
                all_short_windows.append(win)
            if res["srv_decode_tps"] is not None:
                srv_vals.append(res["srv_decode_tps"])
                all_short_srv_tps.append(res["srv_decode_tps"])
            extra = f", srv {res['srv_decode_tps']:.1f} t/s" if res["srv_decode_tps"] is not None else ""
            uflag = "" if res["usage_present"] else " [NO_USAGE]"
            pwr_s = ""
            if res.get("decode_energy"):
                pwr_s = f", pwr={res['decode_energy']['avg_w']:.0f}W"
            print(
                f"SHORT {args.arm} T={temp} {pname}: {res['client_decode_tps']:.1f} t/s "
                f"(tok={res['completion_tokens']}, chunks={res['chunks']}, ttft={res['ttft_ms']:.0f}ms{extra}{pwr_s}{uflag}) "
                f"md5={res['md5']}",
                flush=True,
            )
        med_client = round(statistics.median(client_vals), 2)
        med_srv = round(statistics.median(srv_vals), 2) if srv_vals else None
        med_ttft = round(statistics.median(ttft_vals), 2)
        pwr_t = sampler.power_in_windows(temp_windows)
        energy_t = compute_energy_metrics(pwr_t, med_client, med_srv)
        short_results[tkey]["median_client_tps"] = med_client
        short_results[tkey]["median_srv_tps"] = med_srv
        short_results[tkey]["median_ttft_ms"] = med_ttft
        short_results[tkey]["decode_energy"] = energy_t
        print(
            f"SHORT {args.arm} T={temp} median: {fmt_tps(med_client, med_srv)} t/s, "
            f"ttft={med_ttft:.0f}ms, pwr={fmt_energy(energy_t)}",
            flush=True,
        )

    short_pwr_all = sampler.power_in_windows(all_short_windows)
    short_med_client_all = round(statistics.median(all_short_client_tps), 2) if all_short_client_tps else None
    short_med_srv_all = round(statistics.median(all_short_srv_tps), 2) if all_short_srv_tps else None
    short_energy_all = compute_energy_metrics(short_pwr_all, short_med_client_all, short_med_srv_all)

    prompt_8k_res = None
    prompt_32k_res = None
    if not args.skip_mid:
        if args.prompt_8k and os.path.exists(args.prompt_8k):
            prompt_8k_res = run_prompt_file(
                base_url, f"MID8K {args.arm}", args.prompt_8k, max_tokens=16, timeout=300.0, sampler=sampler
            )
        if args.prompt_32k and os.path.exists(args.prompt_32k):
            prompt_32k_res = run_prompt_file(
                base_url, f"MID32K {args.arm}", args.prompt_32k, max_tokens=16, timeout=300.0, sampler=sampler
            )

    long_result = None
    if not args.skip_long and args.long_prompt and os.path.exists(args.long_prompt):
        long_result = run_prompt_file(
            base_url, f"LONG128K {args.arm}", args.long_prompt, max_tokens=128, timeout=600.0, sampler=sampler
        )

    if args.save_ref and args.ref:
        ref_doc = {
            "generated_at": datetime.datetime.now().isoformat(timespec="seconds"),
            "arm": args.arm,
            "engine": detected_engine,
            "ctx": actual_ctx,
            "r1_expected_md5": R1_EXPECTED_MD5,
            "prompts_t0": {},
        }
        r1_matches = 0
        for pname, _ in PROMPTS:
            pr = short_results["0.0"]["prompts"][pname]
            toks = tokenize_via_server(base_url, pr["text"])
            r1_ok = pr["md5"] == R1_EXPECTED_MD5[pname]
            if r1_ok:
                r1_matches += 1
            ref_doc["prompts_t0"][pname] = {
                "md5": pr["md5"],
                "tokens": pr["completion_tokens"],
                "text": pr["text"],
                "token_ids": toks,
                "matches_r1": r1_ok,
            }
        ref_doc["r1_md5_matches"] = f"{r1_matches}/4"
        os.makedirs(os.path.dirname(os.path.abspath(args.ref)), exist_ok=True)
        with open(args.ref, "w", encoding="utf-8") as f:
            json.dump(ref_doc, f, ensure_ascii=False, indent=2)
        print(f"REF saved to {args.ref} (matches R1 upstream md5: {r1_matches}/4)", flush=True)

    correctness = {
        "ref_path": args.ref if (args.ref and os.path.exists(args.ref)) else None,
        "md5_match_count": 0,
        "status": "NO_REF",
        "per_prompt": {},
    }
    if args.ref and os.path.exists(args.ref):
        with open(args.ref, "r", encoding="utf-8") as f:
            ref_doc = json.load(f)
        ref_prompts = ref_doc.get("prompts_t0") or {}
        matches = 0
        diff_parts = []
        for pname, _ in PROMPTS:
            pr = short_results["0.0"]["prompts"][pname]
            rp = ref_prompts.get(pname) or {}
            ref_md5 = rp.get("md5")
            ok = (ref_md5 == pr["md5"])
            if ok:
                matches += 1
                correctness["per_prompt"][pname] = {"match": True, "md5": pr["md5"], "ref_md5": ref_md5}
            else:
                diff = first_token_diff(base_url, rp.get("text", ""), pr["text"], rp.get("token_ids"))
                correctness["per_prompt"][pname] = {
                    "match": False,
                    "md5": pr["md5"],
                    "ref_md5": ref_md5,
                    "diff": diff,
                }
                pos = diff["first_diff_token"] if diff else "?"
                diff_parts.append(f"{pname}@{pos}")
        correctness["md5_match_count"] = matches
        correctness["status"] = "PASS (4/4 md5)" if matches == 4 else f"DIFF ({matches}/4 md5: {', '.join(diff_parts)})"
    else:
        matches = 0
        for pname, _ in PROMPTS:
            pr = short_results["0.0"]["prompts"][pname]
            ok = (pr["md5"] == R1_EXPECTED_MD5[pname])
            if ok:
                matches += 1
            correctness["per_prompt"][pname] = {"match": ok, "md5": pr["md5"], "ref_md5": R1_EXPECTED_MD5[pname]}
        correctness["md5_match_count"] = matches
        correctness["status"] = f"{'PASS' if matches == 4 else 'DIFF'} ({matches}/4 vs R1 md5)"

    time.sleep(0.3)
    vram_stats = merge_vram_stats(parse_vram_log(args.vram_log), sampler.peak_vram())
    if vram_stats:
        vram_str = f"{vram_stats['peak_mib']} MiB ({vram_stats['peak_gib']:.2f} GiB)"
    elif vram_after_load is not None:
        vram_str = f"{vram_after_load >> 20} MiB (after-load)"
    else:
        vram_str = "niezmierzone"

    ttft_short = short_results["0.0"]["median_ttft_ms"]
    ttft_8k = prompt_8k_res["ttft_ms"] if prompt_8k_res else None
    ttft_32k = prompt_32k_res["ttft_ms"] if prompt_32k_res else None
    ttft_128k = long_result["ttft_ms"] if long_result else None

    pf_8k = fmt_tps(prompt_8k_res["client_prefill_tps"], prompt_8k_res["srv_prefill_tps"]) if prompt_8k_res else "-"
    pf_32k = fmt_tps(prompt_32k_res["client_prefill_tps"], prompt_32k_res["srv_prefill_tps"]) if prompt_32k_res else "-"
    pf_128k = fmt_tps(long_result["client_prefill_tps"], long_result["srv_prefill_tps"]) if long_result else "-"

    t0_str = fmt_tps(short_results["0.0"]["median_client_tps"], short_results["0.0"]["median_srv_tps"])
    t07_str = fmt_tps(short_results["0.7"]["median_client_tps"], short_results["0.7"]["median_srv_tps"])
    dc_128k = fmt_tps(long_result["client_decode_tps"], long_result["srv_decode_tps"]) if long_result else "-"

    pwr_short_str = fmt_energy(short_energy_all)
    pwr_128k_str = fmt_energy(long_result.get("decode_energy") if long_result else None)

    md5_str = f"md5 {correctness['md5_match_count']}/4"
    if correctness["md5_match_count"] == 4:
        md5_str += " PASS"
    else:
        diffs = [
            f"{p}@{correctness['per_prompt'][p].get('diff', {}).get('first_diff_token', '?')}"
            for p, _ in PROMPTS
            if not correctness["per_prompt"].get(p, {}).get("match")
        ]
        if diffs:
            md5_str += f" ({', '.join(diffs)})"

    summary = (
        f"QBENCH {args.arm} | {detected_engine} | {ctx_label} | "
        f"TTFT s/8K/32K/128K {fmt_ttft(ttft_short)}/{fmt_ttft(ttft_8k)}/{fmt_ttft(ttft_32k)}/{fmt_ttft(ttft_128k)} | "
        f"PF 8K/32K/128K {pf_8k} / {pf_32k} / {pf_128k} t/s | "
        f"DEC T0/T07/128K {t0_str} / {t07_str} / {dc_128k} t/s | "
        f"PWR s/128K {pwr_short_str} / {pwr_128k_str} | "
        f"VRAM {vram_str} | {md5_str}"
    )

    out_doc = {
        "mode": "standard",
        "timestamp": datetime.datetime.now().isoformat(timespec="seconds"),
        "arm": args.arm,
        "engine": detected_engine,
        "requested_ctx": args.ctx,
        "actual_ctx": actual_ctx,
        "ctx_below_target": ctx_short,
        "server_cmd": args.cmd_str,
        "server_log": args.server_log,
        "vram_log": args.vram_log,
        "telemetry_log": args.telemetry_log,
        "load_s": round(load_s, 3),
        "lazy_loaded": lazy_loaded,
        "vram_base_mib": args.base_vram_bytes >> 20,
        "vram_after_load_mib": (vram_after_load >> 20) if vram_after_load is not None else None,
        "vram_peak": vram_stats,
        "short": short_results,
        "short_energy_all": short_energy_all,
        "mid8k": prompt_8k_res,
        "mid32k": prompt_32k_res,
        "long128k": long_result,
        "correctness": correctness,
        "summary_line": summary,
    }

    os.makedirs(os.path.dirname(os.path.abspath(args.out_json)), exist_ok=True)
    with open(args.out_json, "w", encoding="utf-8") as f:
        json.dump(out_doc, f, ensure_ascii=False, indent=2)

    print(f"JSON {args.out_json}", flush=True)
    print(summary, flush=True)


if __name__ == "__main__":
    main()
