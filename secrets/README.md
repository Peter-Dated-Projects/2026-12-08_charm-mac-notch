# secrets/

Local-only credential files: service-account JSON, private keys, certificates.
Everything here except this README is gitignored. Pass files to apps by path
in their `.env.*` files, never by copying the contents into the repo.
