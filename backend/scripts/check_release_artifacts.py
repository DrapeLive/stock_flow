"""Reject sensitive artifacts before a backend image is released."""

import sys
from pathlib import Path


ARCHIVE_SUFFIXES = {
    ".7z", ".bak", ".backup", ".db", ".dump", ".gz", ".rar",
    ".sql", ".sqlite", ".sqlite3", ".tar", ".tgz", ".xz", ".zip",
}
KEY_SUFFIXES = {".jks", ".key", ".keystore", ".p12", ".pem", ".pfx"}
SENSITIVE_DIRECTORIES = {"backups", "restore", "media", "~"}
SENSITIVE_FILES = {".pgpass", "local_settings.py", "firebase-service-account.json"}


def forbidden_artifacts(root):
    found = []
    for path in root.rglob("*"):
        relative = path.relative_to(root)
        name = path.name.lower()
        is_environment_file = name.startswith(".env") and name != ".env.example"
        if (
            SENSITIVE_DIRECTORIES.intersection(part.lower() for part in relative.parts)
            or name in SENSITIVE_FILES
            or is_environment_file
            or name.endswith((".err", ".log", ".db-journal", ".db-shm", ".db-wal"))
            or path.suffix.lower() in ARCHIVE_SUFFIXES | KEY_SUFFIXES
        ):
            found.append(relative.as_posix())
    return sorted(found)


if __name__ == "__main__":
    root = Path(sys.argv[1] if len(sys.argv) == 2 else "/app")
    if not root.is_dir():
        sys.exit("Backend artifact check requires an existing image directory.")
    if findings := forbidden_artifacts(root):
        sys.exit("Sensitive or local artifacts in backend image:\n" + "\n".join(findings))
