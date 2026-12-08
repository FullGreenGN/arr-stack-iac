# Contributing

Contributions are welcome through GitHub issues and pull requests.

## Before opening an issue

- Search existing issues for the same problem or proposal.
- For security vulnerabilities, use GitHub's private vulnerability reporting
  instead of a public issue.
- Do not post `.env` contents, credentials, tokens, private keys, or other
  sensitive configuration in issues, pull requests, or logs.

## Pull requests

1. Keep changes focused and explain the motivation and operational impact.
2. Update the README or other documentation when behavior or configuration
   changes.
3. Run `make test`. If you change the bootstrap script, also run
   `python3 -m py_compile bootstrap/bootstrap.py`.
4. Describe validation and any steps maintainers need to deploy or migrate the
   change.

Changes to infrastructure configuration must not silently expose application
ports, weaken VPN routing, or introduce credentials into the repository.
