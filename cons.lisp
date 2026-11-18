;;;; cons.lisp --- build spec for theia, consumed by `cons`.
;;;;
;;;; Cross-OS dev tasks: run `cons` to list them, `cons <target> KEY=VALUE` to run one.
;;;; Replaces the per-project Makefile -- no GNU-make dependency; identical on Linux /
;;;; macOS / Windows. Targets run in cons's warm image; `cons --fresh <target>` uses a
;;;; subprocess sbcl instead. Discovery is automatic once the repo-root
;;;; `sbcl --script bootstrap.lisp` has written the ASDF source-registry drop-in.

(cons:project "theia"
  :system "theia"
  :dynamic-space-size 4096
  :env (".env")
  :params ((out "out" :doc "folder the demo project is written to"))
  :default (build)
  :targets
  ((build :doc "compile theia"
          :load "theia")
   (test  :doc "run the test suite"
          :test "theia/tests")
   (repl  :doc "interactive SBCL REPL (the tree is on the ASDF path)"
          :interactive t)
   (demo  :doc "build the generated demo project into OUT (to open in Camtasia 2025)"
          :load "theia" :call ("theia:demo" :out out))
   (run   :doc "run theia"
          :load "theia" :call ("theia:main"))
   ;; save-lisp-and-die dumps the image and EXITS, so it cannot run in cons's warm
   ;; image -- a :sh target is always a subprocess sbcl. Loads scripts/build-theia.lisp.
   (bin   :doc "dump the standalone bin/theia executable"
          :sh ("sbcl" "--dynamic-space-size" "4096" "--non-interactive"
                      "--load" "scripts/build-theia.lisp"))))
