"""Build the install example from the package artifact, with no registry token."""

from pathlib import Path
import re
import subprocess
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]


def run(cwd, *args):
    subprocess.run(["moon", *args], cwd=cwd, check=True)


def main():
    with tempfile.TemporaryDirectory(prefix="typesense-consumer-") as tmp:
        root = Path(tmp)
        target = root / "artifacts"
        run(ROOT, "package", "--target-dir", str(target))
        (archive,) = (target / "publish").glob("*.zip")
        library = root / "moon-typesense"
        with zipfile.ZipFile(archive) as package:
            required = {"LICENSE", "moon.mod", "moon.pkg", "README.md", "client.mbt"}
            missing = required.difference(package.namelist())
            if missing:
                raise RuntimeError(f"missing package files {sorted(missing)}")
            for member in package.namelist():
                path = Path(member)
                if path.is_absolute() or ".." in path.parts or any(
                    part.startswith(".") or part == "_build" for part in path.parts
                ) or path.suffix in {".pem", ".key", ".log"}:
                    raise RuntimeError(f"unexpected package file {member}")
            package.extractall(library)

        # Compile precisely the snippets the consumer sees. Use a separate
        # module so internal-only methods cannot accidentally pass the check.
        readme = (library / "README.md").read_text(encoding="utf-8")
        imports, entry = re.findall(r"```moonbit\n(.*?)\n```", readme, re.S)
        (dependency,) = re.findall(r'`(import \{ "[^"]+@[^"]+" \})`', readme)
        (members,) = re.findall(r'`(members = \[.*?\])`', readme)
        (root / "moon.work").write_text(members + "\n")
        app = root / "app"
        app.mkdir()
        (app / "moon.mod").write_text(
            'name = "consumer/smoke"\nversion = "0.1.0"\n'
            'preferred_target = "native"\n' + dependency + "\n"
        )
        (app / "moon.pkg").write_text(imports + '\npkgtype(kind: "executable")\n')
        (app / "main.mbt").write_text(entry + "\n", encoding="utf-8")
        run(app, "check", "--deny-warn")
        run(app, "build", "--target", "native")
        print("README consumer compiled against", archive.name)


if __name__ == "__main__":
    main()
