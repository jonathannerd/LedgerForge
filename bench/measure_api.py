"""Measure successful payment requests on a dedicated synthetic workspace."""

import argparse
import concurrent.futures
import json
import math
import time
import urllib.request
import uuid


def request(url, payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    with urllib.request.urlopen(
        urllib.request.Request(url, data=data, headers={"Content-Type": "application/json"}),
        timeout=30,
    ) as response:
        return json.load(response)


def measure(base, worker_count, command_count):
    run = uuid.uuid4().hex[:10]
    wallet = f"load-{run}"
    request(f"{base}/api/accounts", {"name": wallet})

    def pay(n):
        begin = time.perf_counter()
        receipt = request(
            f"{base}/api/transactions",
            {"idempotencyKey": f"bench-{run}-{n}", "from": "treasury", "to": wallet, "dollars": "1.27"},
        )
        if receipt["amountMinor"] != "127":
            raise RuntimeError("Payment receipt amount differed from request")
        return (time.perf_counter() - begin) * 1_000

    begin = time.perf_counter()
    with concurrent.futures.ThreadPoolExecutor(max_workers=worker_count) as pool:
        durations = sorted(pool.map(pay, range(command_count)))
    elapsed = time.perf_counter() - begin
    check = request(f"{base}/api/integrity")
    if not check["verified"]:
        raise RuntimeError(check["message"])

    def percentile(q):
        return durations[max(0, math.ceil(q * command_count) - 1)]

    return {
        "workers": worker_count, "commands": command_count,
        "requestsPerSecond": command_count / elapsed,
        "p50Ms": percentile(0.5), "p95Ms": percentile(0.95), "p99Ms": percentile(0.99),
        "verifiedSequence": check["checkedSequence"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", required=True, help="Base URL of a dedicated synthetic LedgerForge instance")
    args = parser.parse_args()
    base = args.url.rstrip("/")
    if request(f"{base}/api/ready")["database"] != "ready":
        raise RuntimeError("API is not ready")
    runs = [measure(base, workers, size) for size in (100, 300) for workers in (1, 4, 8)]
    print(json.dumps({"api": runs, "scope": "loopback HTTP POST including receipt lookup"}, indent=2))


if __name__ == "__main__":
    main()
