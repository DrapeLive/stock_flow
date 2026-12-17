# S04 backend build artifact isolation

The backend image copied the whole backend checkout. The ignore file covered the designated backups directory and one SQLite filename. Git path metadata for baseline `f9e23e0f` showed three root database dumps and 112 compressed SQL filenames below the restore tree, in addition to the eight files in the excluded backups directory. No archive contents or provenance were inspected.

Docker now filters restores, backups, database files, sensitive archives, local environment and signing files, and logs before uploading the context. The Dockerfile copies the application directories and entry point by name. The image invokes a path-only artifact check before collecting production static assets. The Git-tracked files and authorized backups remain on disk. [Docker build context rules](https://docs.docker.com/build/concepts/context/#dockerignore-files)

An isolated Docker `FROM scratch` context export on 18 December 2026 kept both benign source controls and excluded all nine synthetic negatives: root dump, nested compressed SQL, signing file, nested environment file, SQLite journal, local settings, restored database, designated backup and runtime log. Export took 3.490 seconds with network disabled. The release checker accepted the filtered export and rejected all nine artifacts when run against the original fixture. No application image was published. Logs are under `D:\dev-cache\stockflow-development-builds\controlled-batch2-20261218\release-evidence`.

The complete integrated Dockerfile built locally in 8.841 seconds with the cached Python dependency layer. The in-build check passed before 168 static assets were collected and 482 outputs post-processed. A read-only, network-disabled inspection of the built image also found zero forbidden source artifacts and confirmed the generated static manifest. The local image manifest is `sha256:f7453c1490cb53366d6f740f5375388453d2e6895555ca53171f0c95994b8a47`. Evidence is under `integration-evidence`.

**Build controls PASS on the isolated Docker fixture. Archive provenance and review of any previously produced release image remain separate security acceptance work.**
