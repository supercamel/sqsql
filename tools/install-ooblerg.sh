#!/usr/bin/env bash
# Stage the installed Squirrel module from an Ooblerg custom recipe.
set -euo pipefail
cd "$(dirname "$0")/.."
target=${1:?expected target triple}
prefix=${2:?expected package prefix}
: "${DESTDIR:?expected an empty staging directory}"
case "$target:$prefix" in
    x86_64-linux-gnu:/usr|aarch64-linux-gnu:/usr|x86_64-w64-mingw32:/mingw64) ;;
    *) echo "Unsupported Ooblerg target or prefix" >&2; exit 2 ;;
esac

root=$DESTDIR$prefix
module=$root/share/sqgi/sqsql
private=$module/sqsql
docs=$root/share/doc/sqsql
typelibs=$root/lib/girepository-1.0
install -d "$private" "$docs/examples" "$typelibs"
install -m644 sqsql.nut "$module/"
install -m644 sqsql/*.nut "$private/"
install -m644 README.md "$docs/"
for example in examples/*.nut; do
    # Installed examples work when copied out of the documentation directory.
    sed 's|import("\.\./sqsql\.nut")|import("sqsql.nut")|' "$example" > "$docs/$example"
done

# Use the host compiler with the target's library names.
compile_typelib() {
    local name=$1
    shift
    env -u GI_GIR_PATH -u GI_TYPELIB_PATH -u LD_LIBRARY_PATH \
        /usr/bin/g-ir-compiler "sqsql/$name-1.0.gir" "$@" -o "$typelibs/$name-1.0.typelib"
}

if [[ $target == x86_64-w64-mingw32 ]]; then
    # Ooblerg's sqlite package provides a static archive. Give it a private
    # DLL name so this binding never loads another application's sqlite3.dll.
    sqlite=${PKG_CONFIG_SYSROOT_DIR:?expected the Ooblerg sysroot}$prefix/lib/libsqlite3.a
    dll=libsqsql-sqlite3.dll
    install -d "$root/bin"
    "${CC:-$target-gcc}" -shared -s -o "$root/bin/$dll" \
        -Wl,--no-insert-timestamp,--whole-archive "$sqlite" \
        -Wl,--no-whole-archive,--export-all-symbols
    compile_typelib SqsqlSQLite -l "$dll" -l libglib-2.0-0.dll
    compile_typelib SqsqlRandom
else
    compile_typelib SqsqlSQLite -l libsqlite3.so.0 -l libglib-2.0.so.0
fi
