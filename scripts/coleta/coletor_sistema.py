#!/usr/bin/env python3

import csv
import json
import os
import sys
import time
import subprocess
from datetime import datetime, timezone
from pathlib import Path

INTERVAL = 0.5
CGROUP_ROOT = Path("/sys/fs/cgroup")

CONTAINERS = {
    "minecraft": "so-noisy-neighbor-minecraft",
    "stress": "so-noisy-neighbor-stress",
}

CPU_KEYS = [
    "usage_usec",
    "user_usec",
    "system_usec",
    "nr_periods",
    "nr_throttled",
    "throttled_usec",
]


def read_text(path):
    try:
        return Path(path).read_text().strip()
    except (OSError, PermissionError):
        return ""


def read_key_values(path):
    result = {}
    text = read_text(path)

    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            try:
                result[parts[0]] = int(parts[1])
            except ValueError:
                pass

    return result


def read_cpu_stat():
    text = read_text("/proc/stat")

    for line in text.splitlines():
        if line.startswith("cpu "):
            values = [int(x) for x in line.split()[1:]]
            idle = values[3] + (values[4] if len(values) > 4 else 0)
            total = sum(values)
            return total, idle

    return None


def read_meminfo():
    result = {}

    for line in read_text("/proc/meminfo").splitlines():
        parts = line.replace(":", "").split()
        if len(parts) >= 2:
            try:
                result[parts[0]] = int(parts[1])
            except ValueError:
                pass

    return result


def read_vmstat():
    return read_key_values("/proc/vmstat")


def read_psi(resource):
    result = {}
    text = read_text(f"/proc/pressure/{resource}")

    for line in text.splitlines():
        parts = line.split()
        if not parts:
            continue

        category = parts[0]

        for item in parts[1:]:
            if "=" not in item:
                continue

            key, value = item.split("=", 1)
            result[f"{resource}_{category}_{key}"] = value

    return result


def container_cgroup(container):
    try:
        pid = int(subprocess.check_output(
            ["docker", "inspect", "-f", "{{.State.Pid}}", container],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip())
    except (subprocess.SubprocessError, ValueError):
        return None, None

    if pid <= 0:
        return None, None

    cgroup_text = read_text(f"/proc/{pid}/cgroup")

    for line in cgroup_text.splitlines():
        parts = line.split(":", 2)

        if len(parts) == 3 and parts[0] == "0":
            path = CGROUP_ROOT / parts[2].lstrip("/")
            return pid, path

    return pid, None


def collect_cgroup(container):
    prefix = (
        container.removeprefix("so-noisy-neighbor-") + "_"
    )
    result = {}

    pid, path = container_cgroup(container)
    result[prefix + "pid"] = pid if pid is not None else ""
    
    if path is None or not path.is_dir():
        result[prefix + "cgroup_available"] = 0
        return result

    result[prefix + "cgroup_available"] = 1

    cpu_max = read_text(path / "cpu.max")
    result[prefix + "cpu_max"] = cpu_max

    cpu_stats = read_key_values(path / "cpu.stat")

    for key in CPU_KEYS:
        result[prefix + key] = cpu_stats.get(key, "")

    for filename, column in [
        ("memory.current", "memory_current_bytes"),
        ("memory.max", "memory_max_bytes"),
    ]:
        value = read_text(path / filename)

        if value == "max":
            result[prefix + column] = "max"
        else:
            try:
                result[prefix + column] = int(value)
            except ValueError:
                result[prefix + column] = ""

    result[prefix + "io_stat"] = read_text(path / "io.stat").replace(
        "\n", ";"
    )

    return result


def main():
    if len(sys.argv) >= 2:
        output = Path(sys.argv[1])
    else:
        timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        output = Path("resultados/brutos") / f"sistema-{timestamp}.csv"

    output.parent.mkdir(parents=True, exist_ok=True)

    previous_cpu = read_cpu_stat()
    previous_vmstat = read_vmstat()

    fields = [
        "timestamp_utc",
        "cpu_util_pct",
        "mem_total_kib",
        "mem_available_kib",
        "swap_total_kib",
        "swap_free_kib",
        "pswpin_pages",
        "pswpout_pages",
        "pswpin_delta_pages",
        "pswpout_delta_pages",
    ]

    for resource in ("cpu", "memory", "io"):
        for category in ("some", "full"):
            for key in ("avg10", "avg60", "avg300", "total"):
                fields.append(f"{resource}_{category}_{key}")

    for container in CONTAINERS.values():
        prefix = container.replace("so-noisy-neighbor-", "")
        fields.extend([
            f"{prefix}_pid",
            f"{prefix}_cgroup_available",
            f"{prefix}_cpu_max",
        ])

        for key in CPU_KEYS:
            fields.append(f"{prefix}_{key}")

        fields.extend([
            f"{prefix}_memory_current_bytes",
            f"{prefix}_memory_max_bytes",
            f"{prefix}_io_stat",
        ])

    print(f"Coletando a cada {INTERVAL}s.")
    print(f"Arquivo: {output}")
    print("Interrompa com Ctrl+C.")

    with output.open("w", newline="", buffering=1) as file:
        writer = csv.DictWriter(file, fieldnames=fields)
        writer.writeheader()

        try:
            while True:
                started = time.monotonic()
                row = {
                    "timestamp_utc": datetime.now(timezone.utc).isoformat()
                }

                current_cpu = read_cpu_stat()

                if previous_cpu and current_cpu:
                    total_delta = current_cpu[0] - previous_cpu[0]
                    idle_delta = current_cpu[1] - previous_cpu[1]

                    if total_delta > 0:
                        row["cpu_util_pct"] = round(
                            100.0 * (total_delta - idle_delta) / total_delta,
                            3,
                        )

                previous_cpu = current_cpu

                mem = read_meminfo()
                row["mem_total_kib"] = mem.get("MemTotal", "")
                row["mem_available_kib"] = mem.get("MemAvailable", "")
                row["swap_total_kib"] = mem.get("SwapTotal", "")
                row["swap_free_kib"] = mem.get("SwapFree", "")

                vmstat = read_vmstat()
                row["pswpin_pages"] = vmstat.get("pswpin", "")
                row["pswpout_pages"] = vmstat.get("pswpout", "")

                if previous_vmstat:
                    for key in ("pswpin", "pswpout"):
                        old = previous_vmstat.get(key)
                        new = vmstat.get(key)
                        row[f"{key}_delta_pages"] = (
                            max(0, new - old)
                            if old is not None and new is not None
                            else ""
                        )

                previous_vmstat = vmstat

                for resource in ("cpu", "memory", "io"):
                    row.update(read_psi(resource))

                for container in CONTAINERS.values():
                    row.update(collect_cgroup(container))

                writer.writerow(row)
                file.flush()

                elapsed = time.monotonic() - started
                time.sleep(max(0, INTERVAL - elapsed))

        except KeyboardInterrupt:
            print("\nColeta interrompida pelo utilizador.")


if __name__ == "__main__":
    main()
