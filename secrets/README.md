# secrets

Files in this folder are never committed, only this README is tracked.

`root-password` is optional. If it exists, the build sets the password from its
first line for root in the templates. Create it with access for root only:

```bash
install -m 600 /dev/null secrets/root-password && vi secrets/root-password
```
