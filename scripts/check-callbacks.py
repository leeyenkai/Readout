#!/usr/bin/env python3
"""Finds callbacks that would crash Readout on a real iPhone, without needing one.

A closure written inside a `@MainActor` type belongs to the main actor unless it is marked
`@Sendable`, and Swift 6 checks that as the closure is entered. Hand one to a framework that
calls back on a queue of its own — the pedometer, the audio engine — and the app stops the
first time it is called. It compiles without a warning, and the tests cannot see it, because
the Simulator takes every reading from MockSensorSource (R-71). That is how v0.6.1 shipped
crashing as soon as Motion & Fitness was allowed.

So this compiles the app for a device, reads the compiler's own intermediate output, and lists
every closure handed to an Objective-C framework that carries the check. Each has to be in
DELIVERED_ON_MAIN below, with the reason it is safe, or this fails.

Usage: scripts/check-callbacks.py
"""

import pathlib
import re
import subprocess
import sys
import tempfile

# Add to this only when the framework is *told* to call back on the main queue, or calls the
# closure before returning. Anything else wants `@Sendable` and a hop to the main actor.
DELIVERED_ON_MAIN = {
    "AltimeterProvider.start(_:rate:)": "updates are requested `to: .main`",
    "MotionProvider.startDeviceMotion()": "updates are requested `to: .main`",
    "MotionProvider.startGyroscope()": "updates are requested `to: .main`",
    "static StudioLighting.studioImage()": "UIGraphicsImageRenderer draws before it returns",
    "static ScreenArt.image(accent:)": "UIGraphicsImageRenderer draws before it returns",
}

CHECK = "swift_task_reportUnexpectedExecutor"
ROOT = pathlib.Path(__file__).resolve().parent.parent


def compile_for_device(output):
    sdk = subprocess.run(
        ["xcrun", "--sdk", "iphoneos", "--show-sdk-path"],
        check=True, capture_output=True, text=True,
    ).stdout.strip()
    sources = sorted(str(path) for path in (ROOT / "Readout").rglob("*.swift"))
    result = subprocess.run(
        ["xcrun", "--sdk", "iphoneos", "swiftc", "-emit-sil", "-wmo", "-Onone",
         "-swift-version", "6", "-module-name", "Readout", "-parse-as-library",
         "-target", "arm64-apple-ios26.0", "-sdk", sdk, *sources, "-o", str(output)],
        capture_output=True, text=True,
    )
    if result.returncode != 0:
        sys.exit("The app does not compile for a device:\n" + result.stderr)


def read_functions(path):
    """Each function's readable name, whether it checks its executor, whether it builds an
    Objective-C block, and the functions it refers to."""
    functions, current, comments = {}, None, []
    with open(path) as lines:
        for line in lines:
            if current is None:
                if line.startswith("// "):
                    comments.append(line[3:].strip())
                elif line.startswith("sil ") and line.endswith("{\n"):
                    symbol = re.search(r"@(\S+) :", line).group(1)
                    current = {"name": comments[0] if comments else symbol,
                               "checks": False, "builds_block": False, "refers_to": []}
                    functions[symbol] = current
                else:
                    comments = []
            elif line.startswith("} // end sil"):
                current, comments = None, []
            else:
                current["checks"] |= CHECK in line
                current["builds_block"] |= "init_block_storage_header" in line
                reference = re.search(r"function_ref @(\S+) :", line)
                if reference:
                    current["refers_to"].append(reference.group(1))
    return functions


def main():
    with tempfile.TemporaryDirectory() as folder:
        output = pathlib.Path(folder) / "Readout.sil"
        compile_for_device(output)
        functions = read_functions(output)

    seen, unsafe, allowed = set(), [], set()
    for function in functions.values():
        if not function["builds_block"]:
            continue
        for symbol in function["refers_to"]:
            closure = functions.get(symbol)
            if closure is None or symbol in seen or not closure["name"].startswith("closure "):
                continue
            seen.add(symbol)
            if not closure["checks"]:
                continue
            owner = re.sub(r"^(closure #\d+ in )+", "", closure["name"])
            if owner in DELIVERED_ON_MAIN:
                allowed.add(owner)
            else:
                unsafe.append(closure["name"])

    # A compiler that words its output differently would make this pass by seeing nothing. The
    # callbacks known to be checked have to show up, or it is not looking at anything.
    missing = DELIVERED_ON_MAIN.keys() - allowed
    if missing:
        sys.exit("Expected a main-thread check in these and found none, so either they have "
                 "changed (update DELIVERED_ON_MAIN) or this script can no longer read the "
                 "compiler's output:\n  " + "\n  ".join(sorted(missing)))

    if unsafe:
        sys.exit("These belong to the main actor but are handed to a framework that may call "
                 "them on another thread, which stops the app on a real iPhone. Mark the "
                 "closure `@Sendable` and hop to the main actor inside it:\n  "
                 + "\n  ".join(sorted(unsafe)))

    print(f"{len(seen)} callbacks handed to frameworks; none would be called off the main "
          "thread while belonging to it.")


if __name__ == "__main__":
    main()
