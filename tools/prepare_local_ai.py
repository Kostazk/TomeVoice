"""Install the pinned Android ARM64 llama.cpp runtime for the fork's optional metadata feature."""
import hashlib
import pathlib
import sys
import tarfile
import tempfile
import urllib.request

URL = "https://github.com/ggml-org/llama.cpp/releases/download/b13550/llama-b13550-bin-android-arm64.tar.gz"
SHA256 = "d03888fcb088c886dbbbbd23fe9cbaca9b1fd1f2fe69c6d17c2c40728d89a961"
KEEP = {"llama-server", "libggml.so", "libggml-base.so", "libggml-rpc.so",
        "libllama.so", "libllama-common.so", "libllama-server-impl.so", "libmtmd.so"}


def install(android: pathlib.Path) -> None:
    target = android / "app/src/main/jniLibs/arm64-v8a"
    target.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        archive = pathlib.Path(work) / "runtime.tar.gz"
        urllib.request.urlretrieve(URL, archive)
        with archive.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != SHA256:
                raise RuntimeError("Unexpected llama.cpp archive digest")
        installed = set()
        with tarfile.open(archive, "r:gz") as tar:
            for member in tar:
                name = pathlib.PurePosixPath(member.name).name
                if not member.isfile() or not (name in KEEP or name.startswith("libggml-cpu-android_") and name.endswith(".so")):
                    continue
                dest = target / ("libtomevoice_llama_server.so" if name == "llama-server" else name)
                with tar.extractfile(member) as source, dest.open("wb") as output:
                    while chunk := source.read(1024 * 1024):
                        output.write(chunk)
                installed.add(name)
        with tarfile.open(archive, 'r:gz') as tar:
            licence = next(member for member in tar if pathlib.PurePosixPath(member.name).name == 'LICENSE' and member.isfile())
            assets = android / 'app/src/main/assets/local_article'
            assets.mkdir(parents=True, exist_ok=True)
            (assets / 'llama.cpp-LICENSE.txt').write_bytes(tar.extractfile(licence).read())
        if not KEEP <= installed:
            raise RuntimeError(f"Missing native dependencies: {KEEP - installed}")
        print(f"Installed {len(installed)} verified llama.cpp ARM64 binaries")


if __name__ == "__main__":
    install(pathlib.Path(sys.argv[1]))
