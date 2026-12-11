"""Render the release chart from captured Criterion and HTTP data."""

import csv
import json
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


def main():
    docs = Path(__file__).resolve().parents[1] / "docs"
    measurements = docs / "benchmarks"
    with (measurements / "criterion-release.csv").open() as result:
        means = {row["Name"]: float(row["Mean"]) * 1000 for row in csv.DictReader(result)}
    api = {}
    for name, filename in [("Before", "api-release.json"), ("After", "api-after.json")]:
        records = json.loads((measurements / filename).read_text())["api"]
        api[name] = [row["p95Ms"] for row in records if row["commands"] == 300]
    fig, (growth, latency) = plt.subplots(1, 2, figsize=(11, 3.65), layout="constrained")
    fig.set_facecolor("#f7f7f4")
    colors = ["#6848cb", "#218468"]
    for axis in (growth, latency):
        axis.set_facecolor("#ffffff")
        axis.spines[["top", "right", "bottom", "left"]].set_visible(False)
        axis.grid(axis="y", color="#e8e6e7")
        axis.set_axisbelow(True)
        axis.set_ylabel("Milliseconds")
    sizes = [250, 1000, 4000]
    for label, color, prefix in zip(["Replay", "Verify"], colors, ["replay", "verify-journal"]):
        growth.plot([n + 48 for n in sizes], [means[f"{prefix}/{n}"] for n in sizes],
                    "o-", color=color, linewidth=2.5, label=label)
    growth.set_title("Replay and verification", loc="left", fontweight="bold")
    growth.set_xlabel("Journal entries")
    growth.set_xticks([298, 1048, 4048], ["298", "1,048", "4,048"])
    growth.legend(frameon=False)
    width = 0.32
    for offset, (label, color) in enumerate(zip(api, colors)):
        positions = [i + (offset - .5) * width for i in range(3)]
        bars = latency.bar(positions, api[label], width, label=label, color=color)
        latency.bar_label(bars, fmt="%.1f", fontsize=8, padding=3)
    latency.set_ylim(top=132)
    latency.set_xticks([0, 1, 2], ["1 client", "4 clients", "8 clients"])
    latency.set_title("HTTP p95 · 300 payments", loc="left", fontweight="bold")
    latency.legend(frameon=False)
    fig.savefig(docs / "images" / "performance.png", dpi=145)


if __name__ == "__main__":
    main()
