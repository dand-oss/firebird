"""Check completed ASV Ninja Multi-Config Firebird builds on a Linux host.

Run with the winx and/or osx build directories as positional arguments.
A successful compile alone can hide a dependency on a warm native build.
"""

import argparse
from pathlib import Path
from zipfile import ZipFile


def check_build(build: Path) -> None:
    cache = {}
    for line in (build / "CMakeCache.txt").read_text().splitlines():
        key, _, value = line.partition("=")
        cache[key.partition(":")[0]] = value
    source = Path(cache["CMAKE_HOME_DIRECTORY"])
    native = Path(cache["NATIVE_BUILD_DIR"])
    configured = Path(cache["CMAKE_CACHEFILE_DIR"])
    if not configured.samefile(build):
        raise ValueError(f"{build} was configured in {configured}")
    build = configured

    for config in ("Debug", "Release"):
        # Inspect the actual compilation edges, not just files left by earlier builds.
        manifest = build / "CMakeFiles" / f"impl-{config}.ninja"
        rules = {}
        inputs = set()
        for line in manifest.read_text().splitlines():
            if not line.startswith("build ") or ".epp.master.cpp" not in line:
                continue
            outputs, _, command = line.partition(": ")
            rule, *deps = command.split()
            if rule == "CUSTOM_COMMAND":
                rules[outputs.split()[1]] = set(deps)
            elif rule.startswith("CXX_COMPILER"):
                inputs.update(
                    Path(dep) for dep in deps if dep.endswith(".epp.master.cpp")
                )

        if build / "src/jrd/fun.epp.master.cpp" not in inputs:
            raise ValueError(
                f"{manifest}: engine does not compile the local fun.epp output"
            )
        for cpp in inputs:
            relative = cpp.relative_to(build)
            epp = source / relative.with_suffix("").with_suffix("")
            expected = {str(epp)} | {
                str(native / "src/Release" / name)
                for name in ("bin/boot_gpre", "metadata.fdb", "security.fdb", "msg.fdb")
            }
            missing = expected - rules.get(str(relative), set())
            if missing:
                raise ValueError(f"{cpp}: missing dependencies {missing}")
            host_cpp = native / relative
            if not cpp.is_file() or (host_cpp.exists() and cpp.samefile(host_cpp)):
                raise ValueError(f"{cpp}: missing output or shared with host")
            scratch = cpp.with_suffix(".cpp.d")
            for name in ("yachts.lnk", "security.fdb", "msg.fdb"):
                if (scratch / name).exists():
                    raise ValueError(
                        f"Temporary GPRE database retained: {scratch / name}"
                    )
        print(f"{build.name} {config}: {len(inputs)} target-local GPRE sources")

    if "OSX_CROSS_SYSROOT" in cache:
        include = Path(cache["ICU_INCLUDE_DIR"])
        if not (include / "unicode/ucnv.h").exists():
            with ZipFile(source / "extern/icu/icu_windows.zip") as archive:
                headers = [
                    name
                    for name in archive.namelist()
                    if name.startswith("include/unicode/") and name.endswith(".h")
                ]
                if "include/unicode/ucnv.h" not in headers:
                    raise ValueError("Missing bundled ICU converter header")
                for name in headers:
                    if (
                        build / "extern/icu" / name
                    ).read_bytes() != archive.read(name):
                        raise ValueError(
                            f"{build}: bundled ICU header mismatch in {name}"
                        )
            print(f"{build.name}: {len(headers)} bundled ICU headers")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path, nargs="+")
    for directory in parser.parse_args().build:
        check_build(directory)
