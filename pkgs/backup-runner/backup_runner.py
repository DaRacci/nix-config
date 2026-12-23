#!/usr/bin/env python3
"""Run one rustic backup policy or repository prune described by a JSON plan."""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from pathlib import Path


def log(message):
    print(f"backup-runner: {message}", file=sys.stderr, flush=True)


def install_signal_handlers():
    def request_shutdown(signum, _frame):
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        signal.signal(signal.SIGINT, signal.SIG_IGN)
        log(f"received {signal.Signals(signum).name}, cleaning up")
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, request_shutdown)
    signal.signal(signal.SIGINT, request_shutdown)


def slug(value):
    return re.sub(r"[^A-Za-z0-9_-]+", "_", value).strip("_") or "x"


def run(argv, *, cwd=None, env=None):
    proc = subprocess.run(
        argv,
        cwd=cwd,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )
    output = (proc.stdout or "") + (proc.stderr or "")
    if output.strip():
        sys.stderr.write(output)
        if not output.endswith("\n"):
            sys.stderr.write("\n")
    if proc.returncode != 0:
        raise RuntimeError(f"command failed with {proc.returncode}: {argv!r}")
    return proc.stdout or ""


@contextmanager
def exclusive_lock(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def active_mounts_under(root):
    mounts = []
    try:
        for line in Path("/proc/self/mountinfo").read_text().splitlines():
            fields = line.split()
            if len(fields) <= 4:
                continue
            mount = fields[4]
            if mount == str(root) or mount.startswith(str(root) + "/"):
                mounts.append(Path(mount))
    except OSError:
        pass
    return mounts


def validate_staging_root(path):
    candidate = Path(path)
    if not candidate.is_absolute():
        raise RuntimeError(f"staging root must be an absolute path: {path}")
    resolved = candidate.resolve()
    for base in (Path("/run"), Path("/var/run")):
        if resolved != base and resolved.is_relative_to(base):
            return resolved
    raise RuntimeError(
        f"staging root must be a dedicated directory under /run or /var/run: {path}"
    )


def prune_stale(staging_root):
    for mount in sorted(
        active_mounts_under(staging_root), key=lambda p: len(p.parts), reverse=True
    ):
        log(f"unmounting stale mount {mount}")
        subprocess.run(["umount", str(mount)], check=False)
    if active_mounts_under(staging_root):
        log(
            "stale mounts remain under the staging root, leaving staging contents in place"
        )
        return
    for child in staging_root.iterdir():
        if child.name == "lock":
            continue
        if child.is_dir() and not child.is_symlink():
            shutil.rmtree(child, ignore_errors=True)
        else:
            child.unlink(missing_ok=True)


def zfs_datasets():
    out = run(["zfs", "list", "-H", "-p", "-o", "name,mountpoint"])
    items = []
    for line in out.splitlines():
        parts = line.split("\t")
        if len(parts) != 2:
            continue
        name, mountpoint = parts
        if mountpoint.startswith("/"):
            items.append((name, mountpoint))
    items.sort(key=lambda item: len(item[1]), reverse=True)
    return items


def zfs_resolve(path, datasets):
    for name, mountpoint in datasets:
        if path == mountpoint or path.startswith(mountpoint.rstrip("/") + "/"):
            rel = path[len(mountpoint) :].lstrip("/")
            return name, rel
    raise RuntimeError(f"no zfs dataset contains {path}")


def zfs_snapshot_exists(dataset, snapshot):
    proc = subprocess.run(
        ["zfs", "list", "-H", "-o", "name", f"{dataset}@{snapshot}"],
        text=True,
        capture_output=True,
        check=False,
    )
    return proc.returncode == 0


def zfs_destroy(dataset, snapshot):
    if not zfs_snapshot_exists(dataset, snapshot):
        return False
    proc = subprocess.run(
        ["zfs", "destroy", f"{dataset}@{snapshot}"],
        text=True,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        message = (proc.stderr or proc.stdout or "").strip()
        raise RuntimeError(f"zfs destroy {dataset}@{snapshot} failed: {message}")
    return True


def zfs_changed(dataset, baseline, work):
    proc = subprocess.Popen(
        ["zfs", "diff", "-H", f"{dataset}@{baseline}", f"{dataset}@{work}"],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    first = proc.stdout.readline()
    if first:
        proc.kill()
        proc.wait()
        return True
    _, err = proc.communicate()
    if proc.returncode != 0:
        log(f"zfs diff {dataset} failed, treating as changed: {err.strip()}")
        return True
    return False


def stored_path(persistence_root, path):
    root = persistence_root.rstrip("/")
    if not root:
        return "/" + path.lstrip("/")
    return root + "/" + path.lstrip("/")


def check_nested_datasets(plan, entries, resolved, datasets):
    persistence_root = plan["persistence_root"]
    declared_paths = plan.get("declared_paths")
    if declared_paths is None:
        declared_paths = [entry["path"] for entry in plan.get("entries") or entries]
    declared_datasets = set()
    for path in declared_paths:
        try:
            dataset, _ = zfs_resolve(stored_path(persistence_root, path), datasets)
        except RuntimeError:
            continue
        declared_datasets.add(dataset)

    for entry, dataset, _ in resolved:
        stored = stored_path(persistence_root, entry["path"])
        prefix = stored.rstrip("/") + "/"
        for other_dataset, mountpoint in datasets:
            if other_dataset == dataset:
                continue
            if mountpoint.startswith(prefix) and other_dataset not in declared_datasets:
                raise RuntimeError(
                    f"{entry['path']}: nested dataset {other_dataset} at {mountpoint} "
                    "is not declared as a separate persisted path"
                )


class Staging:
    def __init__(self, base):
        self.base = base
        self.mounts = []

    def _mount(self, argv, target):
        target.parent.mkdir(parents=True, exist_ok=True)
        self.mounts.append(target)
        run(argv)

    def mount_snapshot(self, dataset, snapshot, target):
        target.mkdir(parents=True, exist_ok=True)
        self._mount(
            ["mount", "-t", "zfs", "-o", "ro", f"{dataset}@{snapshot}", str(target)],
            target,
        )

    def bind(self, source, target, kind):
        if kind == "directory":
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            target.touch(exist_ok=True)
        self._mount(["mount", "--bind", str(source), str(target)], target)

    def cleanup(self):
        while self.mounts:
            target = self.mounts.pop()
            proc = subprocess.run(
                ["umount", str(target)],
                text=True,
                capture_output=True,
                check=False,
            )
            if proc.returncode != 0 and target in active_mounts_under(self.base):
                log(f"umount {target} failed: {proc.stderr.strip()}")
        if not active_mounts_under(self.base):
            shutil.rmtree(self.base, ignore_errors=True)


class Rustic:
    def __init__(self, plan):
        self.base = [
            "rustic",
            "-r",
            plan["repository"],
            "-p",
            plan["password_file"],
            "--cache-dir",
            plan["cache_dir"],
            "--no-progress",
            "--log-level",
            "info",
        ]
        self.env = os.environ.copy()
        self.env.pop("RUSTIC_PASSWORD", None)
        for name, path in (plan.get("env_files") or {}).items():
            if not path:
                raise RuntimeError(f"secret for {name} is not configured")
            self.env[name] = Path(path).read_text().rstrip("\n")

    def __call__(self, *args, cwd=None):
        return run(self.base + list(args), cwd=cwd, env=self.env)

    def config_exists(self):
        proc = subprocess.run(
            self.base + ["cat", "config"],
            text=True,
            capture_output=True,
            check=False,
            env=self.env,
        )
        if proc.returncode == 0:
            return True
        message = (proc.stdout or "") + (proc.stderr or "")
        if "No repository config file found" in message:
            return False
        if message.strip():
            sys.stderr.write(message)
        raise RuntimeError("could not read the rustic repository config")


def group_entries(entries):
    groups = {}
    slugs = {}
    for entry in entries:
        raw = entry.get("restoreGroup")
        if raw is None:
            raw = "path:" + entry["path"]
        key = slug(raw)
        if key in slugs and slugs[key] != raw:
            raise RuntimeError(
                f"restore group names collide after slugging: {slugs[key]!r} and {raw!r}"
            )
        slugs[key] = raw
        groups.setdefault(key, []).append(entry)
    return groups


def snapshot_group(entries, datasets, work, freeze_mounts=()):
    hook_entries = [entry for entry in entries if entry.get("consistency") == "hook"]
    units = []
    for entry in hook_entries:
        for unit in entry.get("stopServices") or []:
            if unit not in units:
                units.append(unit)
    pre_commands = [
        entry["preSnapshot"] for entry in hook_entries if entry.get("preSnapshot")
    ]
    post_commands = [
        entry["postSnapshot"] for entry in hook_entries if entry.get("postSnapshot")
    ]

    stopped = []
    hooks_started = False
    frozen = []
    created = []
    error = None
    try:
        for unit in reversed(units):
            stopped.append(unit)
            run(["systemctl", "stop", unit])
        hooks_started = True
        for command in pre_commands:
            run(["bash", "-c", command])
        for mount in freeze_mounts:
            run(["fsfreeze", "--freeze", str(mount)])
            frozen.append(str(mount))
        for dataset in datasets:
            zfs_destroy(dataset, work)
        if datasets:
            created.extend(datasets)
            run(["zfs", "snapshot", *[f"{dataset}@{work}" for dataset in datasets]])
    except BaseException as exc:  # noqa: BLE001 - signal cleanup must unwind the finally blocks
        error = exc
    finally:
        follow_errors = []
        for mount in reversed(frozen):
            try:
                run(["fsfreeze", "--unfreeze", mount])
            except Exception as exc:  # noqa: BLE001
                log(f"fsfreeze --unfreeze {mount} failed: {exc}")
                follow_errors.append(exc)
        frozen.clear()
        if hooks_started:
            for command in post_commands:
                try:
                    run(["bash", "-c", command])
                except Exception as exc:  # noqa: BLE001
                    log(f"postSnapshot failed: {exc}")
                    follow_errors.append(exc)
        for unit in stopped:
            try:
                run(["systemctl", "start", unit])
            except Exception as exc:  # noqa: BLE001
                log(f"failed to start {unit}: {exc}")
                follow_errors.append(exc)
        if error is None and follow_errors:
            error = follow_errors[0]
    if error is not None:
        for dataset in created:
            try:
                zfs_destroy(dataset, work)
            except Exception as exc:  # noqa: BLE001
                log(f"failed to destroy {dataset}@{work}: {exc}")
        raise error
    return created


def forget(rustic, plan, group_key):
    policy = plan["policy"]
    keep = plan.get("keep") or {}
    args = [
        "forget",
        "--filter-tags",
        f"policy:{policy},group:{group_key}",
        "--group-by",
        "host,label,tags",
        "--keep-last",
        "1",
    ]
    for name in ("hourly", "daily", "weekly", "monthly"):
        count = int(keep.get(name, 0))
        if count > 0:
            args.extend([f"--keep-{name}", str(count)])
    rustic(*args)


def rotate_baselines(group_key, snapshots, work, baseline):
    errors = []
    for dataset in snapshots:
        try:
            zfs_destroy(dataset, baseline)
            run(["zfs", "rename", f"{dataset}@{work}", f"{dataset}@{baseline}"])
        except Exception as exc:  # noqa: BLE001
            log(f"{group_key}: could not rotate baseline on {dataset}: {exc}")
            errors.append(exc)
    if errors:
        raise RuntimeError(
            f"{group_key}: failed to rotate baseline on {len(errors)} dataset(s)"
        )


def backup_group(plan, group_key, entries, datasets, rustic):
    policy = plan["policy"]
    persistence_root = plan["persistence_root"].rstrip("/") or "/"
    resolved = []
    for entry in entries:
        stored = stored_path(persistence_root, entry["path"])
        dataset, rel = zfs_resolve(stored, datasets)
        resolved.append((entry, dataset, rel))
    check_nested_datasets(plan, entries, resolved, datasets)
    group_datasets = sorted({dataset for _, dataset, _ in resolved})

    dataset_mountpoints = dict(datasets)
    freeze_mounts = []
    for entry, dataset, _ in resolved:
        if entry.get("consistency") == "freeze":
            mountpoint = dataset_mountpoints.get(dataset)
            if mountpoint is None:
                raise RuntimeError(
                    f"cannot freeze {entry['path']}: dataset {dataset} has no mountpoint"
                )
            if mountpoint not in freeze_mounts:
                freeze_mounts.append(mountpoint)

    work = f"backup-{policy}-{group_key}-work"
    baseline = f"backup-{policy}-{group_key}-baseline"
    staging = Staging(Path(plan["staging_root"]) / policy / group_key)

    snapshots = []
    backup_done = False
    try:
        snapshots = snapshot_group(entries, group_datasets, work, freeze_mounts)
        changed = [
            dataset
            for dataset in group_datasets
            if not zfs_snapshot_exists(dataset, baseline)
            or zfs_changed(dataset, baseline, work)
        ]
        if not changed:
            log(f"{group_key}: no dataset changed since the last backup, skipping")
            return False

        targets = {}
        for dataset in snapshots:
            target = staging.base / "snap" / slug(dataset)
            staging.mount_snapshot(dataset, work, target)
            targets[dataset] = target
        for entry, dataset, rel in resolved:
            source = targets[dataset] / rel if rel else targets[dataset]
            target = staging.base / "root" / entry["path"].lstrip("/")
            staging.bind(source, target, entry["kind"])

        sources = ["./" + entry["path"].lstrip("/") for entry in entries]
        rustic(
            "backup",
            "--tag",
            f"policy:{policy}",
            "--tag",
            f"group:{group_key}",
            *sources,
            cwd=str(staging.base / "root"),
        )
        backup_done = True
        rotate_baselines(group_key, snapshots, work, baseline)
        forget(rustic, plan, group_key)
        log(f"{group_key}: backup complete")
        return True
    finally:
        staging.cleanup()
        if not backup_done:
            for dataset in snapshots:
                try:
                    zfs_destroy(dataset, work)
                except Exception as exc:  # noqa: BLE001
                    log(
                        f"{group_key}: could not destroy work snapshot on {dataset}: {exc}"
                    )


def write_metrics(plan, started):
    path = plan.get("textfile_path")
    if not path:
        return
    target = Path(path)
    parent = target.parent
    try:
        created_parent = not parent.exists()
        parent.mkdir(mode=0o755, parents=True, exist_ok=True)
        if created_parent:
            os.chmod(parent, 0o755)
        parent_stat = parent.lstat()
        if not stat.S_ISDIR(parent_stat.st_mode):
            log(f"refusing to write metrics: {parent} is not a directory")
            return
        if parent_stat.st_uid != os.geteuid() or parent_stat.st_mode & 0o022:
            log(
                f"refusing to write metrics into {parent}: "
                f"must be owned by uid {os.geteuid()} and not writable by group or others"
            )
            return
        policy = plan["policy"]
        elapsed = time.monotonic() - started
        lines = [
            "# HELP backup_last_success_timestamp_seconds Unix timestamp of the last successful backup policy run.",
            "# TYPE backup_last_success_timestamp_seconds gauge",
            f'backup_last_success_timestamp_seconds{{policy="{policy}"}} {time.time():.0f}',
            "# HELP backup_last_run_duration_seconds Duration of the last successful backup policy run.",
            "# TYPE backup_last_run_duration_seconds gauge",
            f'backup_last_run_duration_seconds{{policy="{policy}"}} {elapsed:.3f}',
            "",
        ]
        fd, tmp_name = tempfile.mkstemp(
            dir=parent, prefix=f".{target.name}.", suffix=".tmp"
        )
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write("\n".join(lines))
                handle.flush()
                os.fchmod(handle.fileno(), 0o644)
                if os.geteuid() == 0:
                    os.fchown(handle.fileno(), 0, 0)
                os.fsync(handle.fileno())
            os.replace(tmp_name, target)
        except BaseException:
            try:
                os.unlink(tmp_name)
            except FileNotFoundError:
                pass
            raise
    except OSError as exc:
        log(f"failed to write metrics to {path}: {exc}")


def run_backup(plan):
    entries = plan.get("entries") or []
    if not entries:
        log("plan has no entries")
        return 0
    rustic = Rustic(plan)
    if not rustic.config_exists():
        log("repository is not initialised, creating it")
        rustic("init")
    datasets = zfs_datasets()
    groups = group_entries(entries)
    started = time.monotonic()
    failures = 0
    for group_key, group_entries_list in groups.items():
        try:
            backup_group(plan, group_key, group_entries_list, datasets, rustic)
        except Exception as exc:  # noqa: BLE001
            failures += 1
            log(f"{group_key}: failed: {exc}")
    if failures:
        log(f"{failures} group(s) failed")
        return 1
    write_metrics(plan, started)
    return 0


def run_prune(plan):
    rustic = Rustic(plan)
    if not rustic.config_exists():
        log("repository is not initialised, skipping prune")
        return 0
    args = plan.get("args") or ["prune"]
    rustic(*args)
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plan", type=Path)
    args = parser.parse_args(argv)
    plan = json.loads(args.plan.read_text())
    plan.setdefault("staging_root", "/run/backup")
    plan.setdefault("cache_dir", "/var/cache/backup/rustic")
    Path(plan["cache_dir"]).mkdir(parents=True, exist_ok=True)
    staging_root = validate_staging_root(plan["staging_root"])
    plan["staging_root"] = str(staging_root)
    staging_root.mkdir(parents=True, exist_ok=True)
    with exclusive_lock(staging_root / "lock"):
        prune_stale(staging_root)
        mode = plan.get("mode", "backup")
        if mode == "prune":
            return run_prune(plan)
        if mode == "backup":
            return run_backup(plan)
        raise RuntimeError(f"unknown plan mode: {mode}")


if __name__ == "__main__":
    install_signal_handlers()
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        log(str(exc))
        sys.exit(1)
