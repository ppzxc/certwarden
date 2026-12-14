# certwarden

## Development

Run these commands from the repository root.

| Command | Purpose |
| --- | --- |
| `make help` | List available targets |
| `make lint` | Run shellcheck, shfmt, checkbashisms, and hadolint |
| `make test` | Run shell tests and Bats tests, including local etcd integration tests |
| `make test-image` | Build the Docker image and verify its pinned tools |
| `make test-e2e` | Run the Pebble, etcd, and APISIX end-to-end test |
| `make ci` | Run lint, test, image, and end-to-end checks in order |
| `make clean` | Remove `.cache`, including downloaded test tools |

`make test` does not require Docker. On the first run, it downloads the pinned
Bats and etcd test dependencies into `.cache`. Lint tools are also downloaded
there on demand.

`make test-image` and `make test-e2e` require Docker. Initialize submodules
before running the image or end-to-end checks:

```sh
git submodule update --init --recursive
```

Running `make` without a target shows the same help as `make help`.
