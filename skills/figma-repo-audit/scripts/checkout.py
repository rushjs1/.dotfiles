"""Select, fingerprint and launch the requested Git checkout."""

import contextlib
import functools
import hashlib
import os
import signal
import shutil
import secrets
import urllib.request
import socket
import subprocess
import tempfile
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote

import psutil


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(root, *args):
    r = subprocess.run(["git", "-C", str(root), *args], capture_output=True)
    require(
        r.returncode == 0,
        r.stderr.decode(errors="replace").strip() or "Git operation failed",
    )
    return r.stdout


@contextlib.contextmanager
def checkout(repo, ref):
    root = Path(
        os.fsdecode(git(repo, "rev-parse", "--show-toplevel")).rstrip("\n")
    ).resolve()
    if ref is None:
        yield root
        return
    commit = (
        git(root, "rev-parse", "--verify", "--end-of-options", ref + "^{commit}")
        .decode()
        .strip()
    )
    with tempfile.TemporaryDirectory(prefix="figma-audit-checkout-") as tmp:
        # Resolve the temp root (a symlink on macOS) so containment checks compare like paths.
        work = Path(tmp).resolve() / "worktree"
        git(root, "worktree", "add", "--quiet", "--detach", str(work), commit)
        try:
            yield work
        finally:
            git(root, "worktree", "remove", "--force", str(work))


def has_ignored_inputs(root):
    if git(
        root,
        "ls-files",
        "--others",
        "--ignored",
        "--exclude-standard",
        "--directory",
        "-z",
    ):
        return True
    if (root / ".gitmodules").is_file():
        for entry in git(root, "ls-files", "--stage", "-z").split(b"\0"):
            if entry.startswith(b"160000 "):
                sub = root / os.fsdecode(entry.split(b"\t", 1)[1])
                if (sub / ".git").exists() and has_ignored_inputs(sub):
                    return True
    return False


def copy_working_source(source, destination):
    # A local object-sharing clone preserves the Git revision without copying its
    # history. Materialize only the Git-visible working files, including edits.
    subprocess.run(
        [
            "git",
            "clone",
            "--quiet",
            "--shared",
            "--no-checkout",
            "--",
            str(source),
            str(destination),
        ],
        check=True,
        capture_output=True,
    )
    head = git(source, "rev-parse", "HEAD").decode().strip()
    branch = (
        git(source, "symbolic-ref", "-q", "HEAD").decode().strip()
        if git(source, "branch", "--show-current").strip()
        else None
    )
    if branch:
        git(destination, "symbolic-ref", "HEAD", branch)
        git(destination, "update-ref", branch, head)
    else:
        git(destination, "update-ref", "--no-deref", "HEAD", head)
    exclusions = Path(
        os.fsdecode(
            git(
                source,
                "rev-parse",
                "--path-format=absolute",
                "--git-path",
                "info/exclude",
            )
        ).rstrip("\n")
    )
    if exclusions.is_file():
        shutil.copyfile(exclusions, destination / ".git/info/exclude")
    index = git(source, "ls-files", "--stage", "-z")
    git(destination, "read-tree", "--empty")
    updated = subprocess.run(
        ["git", "-C", str(destination), "update-index", "-z", "--index-info"],
        input=index,
        capture_output=True,
    )
    require(updated.returncode == 0, "Could not reproduce the selected Git index")
    submodules = {
        os.fsdecode(row.split(b"\t", 1)[1])
        for row in index.split(b"\0")
        if row.startswith(b"160000 ")
    }
    entries = git(
        source, "ls-files", "--cached", "--others", "--exclude-standard", "-z"
    )
    for raw in sorted(set(entries.split(b"\0")) - {b""}):
        name = os.fsdecode(raw)
        src, dst = source / name, destination / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        if name in submodules:
            if (src / ".git").exists():
                copy_working_source(src, dst)
        elif src.is_symlink():
            target = os.readlink(src)
            require(
                not os.path.isabs(target) and src.resolve().is_relative_to(source),
                "The source contains a symlink pointing outside the isolated checkout: "
                + name,
            )
            dst.symlink_to(target)
        elif src.is_file():
            shutil.copy2(src, dst)
        elif src.exists() and not src.is_dir():
            raise ValueError("Cannot reproduce source entry: " + name)


@contextlib.contextmanager
def runtime_checkout(root, app):
    if "command" not in app or not has_ignored_inputs(root):
        yield root
        return
    with tempfile.TemporaryDirectory(prefix="figma-audit-source-") as tmp:
        dest = Path(tmp).resolve() / "checkout"
        copy_working_source(root, dest)
        yield dest


def identity(root, exclude_new=()):
    head = git(root, "rev-parse", "HEAD").decode().strip()
    status = git(
        root,
        "status",
        "--porcelain=v1",
        "-z",
        "--untracked-files=no",
        "--ignore-submodules=none",
    )
    untracked = sorted(
        os.fsdecode(n)
        for n in git(root, "ls-files", "--others", "--exclude-standard", "-z").split(
            b"\0"
        )
        if n and os.fsdecode(n) not in exclude_new
    )
    h = hashlib.sha256()
    h.update(head.encode())
    h.update(status)
    if status:
        with tempfile.TemporaryFile() as tmp:
            subprocess.run(
                [
                    "git",
                    "-C",
                    str(root),
                    "diff",
                    "--no-ext-diff",
                    "--no-textconv",
                    "--binary",
                    "HEAD",
                    "--",
                ],
                stdout=tmp,
                check=True,
            )
            tmp.seek(0)
            for data in iter(lambda: tmp.read(1024 * 1024), b""):
                h.update(data)
    for name in untracked:
        path = root / name
        h.update(os.fsencode(name) + b"\0")
        if path.is_symlink():
            h.update(os.fsencode(os.readlink(path)))
        elif path.is_file():
            with path.open("rb") as f:
                h.update(hashlib.file_digest(f, "sha256").digest())
        else:
            raise ValueError("Cannot fingerprint an untracked entry: " + name)
    if (root / ".gitmodules").is_file():
        for entry in git(root, "ls-files", "--stage", "-z").split(b"\0"):
            if entry.startswith(b"160000 "):
                name = os.fsdecode(entry.split(b"\t", 1)[1])
                sub = root / name
                if (sub / ".git").exists():
                    h.update(os.fsencode(name) + identity(sub)["treeDigest"].encode())
    paths = set(untracked)
    if status:
        for args in (
            ("diff", "HEAD", "--name-only", "-z", "--"),
            ("diff", "--cached", "--name-only", "-z", "--"),
        ):
            paths.update(os.fsdecode(n) for n in git(root, *args).split(b"\0") if n)
    return dict(
        commit=head,
        changedPaths=sorted(paths),
        branch=git(root, "branch", "--show-current").decode().strip() or "detached",
        dirty=bool(status or untracked),
        untrackedPaths=untracked,
        treeDigest=h.hexdigest(),
    )


def argv(value):
    require(
        isinstance(value, list)
        and value
        and all(isinstance(x, str) and x for x in value),
        "Expected a nonempty command argument list",
    )
    return value


def within(root, name):
    path = (root / name).resolve()
    require(
        path.is_relative_to(root), "Path leaves the selected checkout: " + str(name)
    )
    return path


class Static(SimpleHTTPRequestHandler):
    def translate_path(self, path):
        f = Path(super().translate_path(path)).resolve()
        root = Path(self.directory)
        return str(f) if f.is_relative_to(root) else os.devnull

    def send_head(self):
        response = super().send_head()
        if response is not None and isinstance(getattr(response, "name", None), str):
            p = Path(response.name)
            with self.server.receipt_lock:
                stamp = file_stamp(os.fstat(response.fileno()))
                if p in self.server.receipts and self.server.receipts[p] != stamp:
                    self.server.changed_asset = p
                self.server.receipts[p] = stamp
        return response

    def log_message(self, *args):
        pass


def listener_host(proc, port):
    if proc.poll() is not None:
        return False
    try:
        parent = psutil.Process(proc.pid)
        for p in [parent, *parent.children(recursive=True)]:
            try:
                for c in p.net_connections(kind="tcp"):
                    if (
                        c.status == psutil.CONN_LISTEN
                        and c.laddr.port == port
                        and c.laddr.ip in ("127.0.0.1", "0.0.0.0", "::", "::1")
                    ):
                        return "[::1]" if ":" in c.laddr.ip else "127.0.0.1"
            except psutil.NoSuchProcess:
                continue
    except psutil.NoSuchProcess:
        pass
    return False


def file_stamp(st):
    return st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns


def ignored_inventory(root, directories):
    # Compare two filesystem observations. The kernel's file clock can lag time.time_ns().
    names = git(
        root,
        "ls-files",
        "--others",
        "--ignored",
        "--exclude-standard",
        "-z",
        "--",
        *(str(p.relative_to(root)) for p in directories),
    )
    return {
        p: file_stamp(p.stat())
        for entry in names.split(b"\0")
        if entry and (p := root / os.fsdecode(entry)).is_file()
    }


def check_receipts(files, root, before):
    if not files:
        return
    require(
        all(p.is_relative_to(root) for p in files),
        "Static server encountered a resource outside the checkout",
    )
    paths = b"\0".join(os.fsencode(p.relative_to(root)) for p in files) + b"\0"
    ignored = subprocess.run(
        ["git", "-C", str(root), "check-ignore", "-z", "--stdin"],
        input=paths,
        capture_output=True,
    )
    require(
        ignored.returncode in (0, 1),
        "Could not establish source identity of served assets",
    )
    for name in ignored.stdout.split(b"\0"):
        if name:
            p = root / os.fsdecode(name)
            require(
                before is not None and before.get(p) != files[p],
                "An ignored asset was not built by this run: "
                + os.fsdecode(name)
                + ". Run a fresh production build in app.prepare.",
            )


def runtime_proof(origin, root, config, candidates, nonce, prepared):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def matches(path):
        require(
            path.startswith("/")
            and not path.startswith("//")
            and "?" not in path
            and "#" not in path,
            "Invalid checkout proof route",
        )
        try:
            with opener.open(origin + path, timeout=2) as response:
                return (
                    response.geturl() == origin + path
                    and response.read(256).strip() == nonce.encode()
                )
        except OSError:
            return False

    if config is not None and set(config) == {"route"}:
        require(
            matches(config["route"]),
            "Runtime proof endpoint did not return FIGMA_AUDIT_NONCE from this launch",
        )
        return "launch nonce endpoint", None, None
    for directory, prefix in candidates:
        if not directory.is_dir():
            continue
        require(
            directory.resolve().is_relative_to(root),
            "Checkout proof directory leaves the checkout",
        )
        with tempfile.NamedTemporaryFile(
            mode="w", dir=directory, prefix="figma-checkout-", suffix=".txt"
        ) as proof:
            proof.write(nonce)
            proof.flush()
            if matches(prefix.rstrip("/") + "/" + Path(proof.name).name):
                marker = Path(proof.name).relative_to(root)
                result = subprocess.run(
                    ["git", "-C", str(root), "check-ignore", "-q", "--", str(marker)]
                )
                require(
                    result.returncode in (0, 1),
                    "Could not verify the server's public mount",
                )
                require(
                    prepared or result.returncode == 1,
                    "Serving an ignored build directory requires a fresh build in app.prepare.",
                )
                return (
                    "checkout-served nonce file",
                    directory.resolve(),
                    prefix.rstrip("/"),
                )
    raise ValueError(
        "The launched server did not serve the checkout proof. Set app.proof to its public directory and URL prefix, or a launch nonce endpoint."
    )


def public_mounts(root, cwd, config):
    if config is not None and set(config) == {"route"}:
        return []
    if config is not None:
        require(
            isinstance(config, dict) and set(config) == {"directory", "urlPrefix"},
            "Invalid app.proof configuration",
        )
        return [(within(root, config["directory"]), config["urlPrefix"])]
    else:
        return [(cwd / d, "/") for d in ("public", "web", "wwwroot", "static", ".")]


def requested_files(mount, prefix, paths):
    files = {}
    for path in paths:
        path = unquote(path)
        if not path.startswith(prefix + "/"):
            continue
        file = within(mount, path[len(prefix) + 1 :].lstrip("/"))
        if not file.exists() and (mount / "index.html").is_file():
            file = within(mount, "index.html")
        if file.is_dir():
            file = within(mount, file.relative_to(mount) / "index.html")
        if file.is_file():
            files[file] = file_stamp(file.stat())
    return files


def prepare_output(root, app):
    if "prepare" not in app:
        return None
    name = app.get("outputRoot") or app.get(
        "staticRoot", (app.get("proof") or {}).get("directory")
    )
    return within(root, name) if name is not None else None


@contextlib.contextmanager
def launch(root, app, diagnostics):
    require(isinstance(app, dict), "Specify app.staticRoot or app.command")
    require(
        set(app)
        <= {
            "staticRoot",
            "command",
            "cwd",
            "prepare",
            "timeoutSeconds",
            "proof",
            "outputRoot",
        },
        "Unrecognized application setting",
    )
    require(
        ("staticRoot" in app) != ("command" in app),
        "Choose one static root or launch command",
    )
    cwd = within(root, app.get("cwd", "."))
    timeout = app.get("timeoutSeconds", 60)
    require(
        type(timeout) in (int, float) and 0 < timeout <= 1800,
        "Invalid application timeout",
    )
    static = within(root, app["staticRoot"]) if "staticRoot" in app else None
    mounts = [] if static else public_mounts(root, cwd, app.get("proof"))
    before = None
    if "prepare" in app:
        directories = [static] if static else [p for p, _ in mounts]
        before = ignored_inventory(root, directories) if directories else {}
        with tempfile.TemporaryFile() as log:
            result = subprocess.run(
                argv(app["prepare"]),
                env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
                cwd=cwd,
                stdout=log,
                stderr=subprocess.STDOUT,
                timeout=timeout,
            )
            if result.returncode:
                log.seek(max(0, log.tell() - 1200))
                tail = log.read().decode(errors="replace").strip()
                raise ValueError(f"Preparation exited {result.returncode}. {tail}")
    if "staticRoot" in app:
        path = within(root, app["staticRoot"])
        require(path.is_dir(), "Static root is missing: " + str(app["staticRoot"]))
        if not app.get("prepare"):
            rel = path.relative_to(root)
            ignored = subprocess.run(
                ["git", "-C", str(root), "check-ignore", "-q", str(rel)],
                capture_output=True,
            )
            require(
                ignored.returncode != 0,
                "Ignored static build directory requires a prepare command to build this checkout",
            )
        handler = functools.partial(Static, directory=str(path))
        with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            server.receipts = {}
            server.changed_asset = None
            server.receipt_lock = threading.Lock()
            t = threading.Thread(
                target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True
            )
            t.start()
            try:

                def verify_static(paths=()):
                    require(t.is_alive(), "Static server stopped")
                    with server.receipt_lock:
                        require(
                            server.changed_asset is None,
                            "A served asset changed during this audit: "
                            + str(server.changed_asset),
                        )
                        files = dict(server.receipts)
                    check_receipts(files, root, before)

                yield (
                    f"http://127.0.0.1:{server.server_port}",
                    verify_static,
                    "checkout-owned static server",
                )
            finally:
                server.shutdown()
                t.join()
        return
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    cmd = [arg.replace("{port}", str(port)) for arg in argv(app["command"])]
    nonce = secrets.token_hex(32)
    with (
        tempfile.TemporaryFile() as log,
        subprocess.Popen(
            cmd,
            cwd=cwd,
            env={
                **os.environ,
                "PYTHONDONTWRITEBYTECODE": "1",
                "PORT": str(port),
                "HOST": "127.0.0.1",
                "FIGMA_AUDIT_NONCE": nonce,
            },
            stdout=log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        ) as proc,
    ):
        measured_files = {}

        def verify(paths=()):
            require(
                listener_host(proc, port) == host,
                "The running application no longer owns the test port",
            )

            if mount is not None:
                files = requested_files(mount, prefix, paths)
                for path, stamp in files.items():
                    require(
                        path not in measured_files or stamp == measured_files[path],
                        "A served asset changed during this audit: " + str(path),
                    )
                measured_files.update(files)
                check_receipts(files, root, before)

        try:
            deadline = time.monotonic() + timeout
            while not (host := listener_host(proc, port)):
                require(
                    proc.poll() is None,
                    f"Launch command exited {proc.returncode} before owning the test port",
                )
                require(
                    time.monotonic() < deadline,
                    "Launch command did not own the assigned port. Bind to {port} or PORT.",
                )
                time.sleep(0.05)
            origin = f"http://{host}:{port}"
            proof, mount, prefix = runtime_proof(
                origin, root, app.get("proof"), mounts, nonce, before is not None
            )
            yield origin, verify, proof
        finally:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGTERM)
            try:
                proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                pass
            # The launcher can exit before its worker processes.
            with contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGKILL)
            length = os.fstat(log.fileno()).st_size
            diagnostics["runtimeLogTail"] = (
                os.pread(log.fileno(), 1400, max(0, length - 1400))
                .decode(errors="replace")
                .strip()
            )
