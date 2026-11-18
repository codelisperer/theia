# Dependencies

Every system theia depends on, and why. AGENTS.md asks for a conscious minimum: add
a line here in the same commit that adds a `:depends-on`.

| System | From | Why |
|---|---|---|
| `cons/env` | Ouranos | Loads `.env` configuration. |
| `clingon` | Quicklisp | The command-line interface (`validate`, `build`, `demo`). |
| `com.inuoe.jzon` | Quicklisp | Reading cvir and writing `.tscproj` JSON. The only JSON library Ouranos allows. |
| `aion/path`, `aion/fs` | Ouranos | Resolving media paths, copying media, deleting a bundle on `--force`. |
| `aion/log` | Ouranos | Logging what the build wrote. |
| `coalton` | A git checkout at the commit in Ouranos `coalton.pin` | The typed core, `src/core.lisp`. |
| `aion/boundary` | Ouranos | Checks the elements of each list the CL shell passes into the core, which Coalton does not check itself (Ouranos `docs/coalton-patterns.md` section 5y). |

| `sb-md5` | SBCL contrib | Cache keys for spoken narration (`src/narrate.lisp`): the MD5 of engine, voice and text names the cached WAV. |

Tests add `fiveam` (Quicklisp).
