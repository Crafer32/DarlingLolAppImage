# Open darling-lol pull requests

Diffs of pull requests that are still open upstream, kept here to try them in a build before they
are merged. `build.sh` applies `UPSTREAM_PRS` in order on top of `DARLING_LOL_REF` (`cf1fc55`).
Each diff is taken against the tree with the previous ones already applied, so keep the order.
Drop a file once its PR is merged (and regenerate the ones after it if they no longer apply).

| PR | What it fixes |
|---|---|
| [#171](https://github.com/lucannez64/darling-lol/pull/171) | Riot Client 142: `ERR_NETWORK_CHANGED` (`%rdx` after send) and the sandbox profile ABI |
| [#175](https://github.com/lucannez64/darling-lol/pull/175) | Riot Client 142: crashes on click, paste and GPU startup (the part of #157 main still lacks) |
| [#176](https://github.com/lucannez64/darling-lol/pull/176) | Fresh installs: Riot Client 142 crashing on a missing QuickLookUI |
| [#188](https://github.com/lucannez64/darling-lol/pull/188) | Riot Client 143: relink Security when its export list changes, MediaPlayer selectors |
| [#173](https://github.com/lucannez64/darling-lol/pull/173) | AppKit: `getRectsBeingDrawn` out-parameters start empty |
| [#161](https://github.com/lucannez64/darling-lol/pull/161) | Discord IPC sockets bridged into the guest (Rich Presence) |
| [#185](https://github.com/lucannez64/darling-lol/pull/185) | SIP: gate `removexattr`, `chmod_extended`, `setattrlist` and `mknod` |
| [#186](https://github.com/lucannez64/darling-lol/pull/186) | Launcher reports the client exit status and the last guest log line |
| [#189](https://github.com/lucannez64/darling-lol/pull/189) | Tool that lists every missing import of a client bundle at once |
| [#182](https://github.com/lucannez64/darling-lol/pull/182) | Game patch 26.22: constant vertex layouts and shader attribute reflection (black screen / crash after loading). Conflicts with #175 in `patches/metal.patch`: resolved on the Metal sources and the patch regenerated |
| `pr188-manifest.diff` | `upstream/manifest.json`: `security.patch` touches 13 files once #175 and #188 are both in |

Left out: #157 (superseded by #175), #180 (same fix as #182; #182 was tested on AMD with this set),
#187 (packaging change, not needed here).
