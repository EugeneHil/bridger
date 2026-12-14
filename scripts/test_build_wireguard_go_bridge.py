import os
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(__file__), "build-wireguard-go-bridge.sh")
RUNTIME = "wireguard-go-bridge/goroot/src/runtime"
LOCK = "wireguard-go-bridge.lock"

GO_STUB = """#!/bin/sh
echo "go version go1.19.13 darwin/arm64"
"""

OTHER_GO_STUB = """#!/bin/sh
echo "go version go1.99.0 darwin/arm64"
"""

# Stands in for WireGuardKit's Makefile: records its arguments and lays down the
# outputs whose presence the script checks.
MAKE_STUB = """#!/bin/sh
echo "$@" > "$STUB_MAKE_LOG"
[ "$STUB_MAKE_MODE" = fail ] && exit 3
runtime="$CONFIGURATION_TEMP_DIR/__RUNTIME__"
mkdir -p "$runtime"
if [ "$STUB_MAKE_MODE" = unpatched ]; then symbol=libc_mach_absolute_time; else symbol=libc_mach_continuous_time; fi
echo "//go:cgo_import_dynamic $symbol mach_absolute_time" > "$runtime/sys_darwin.go"
echo "CALL $symbol(SB)" > "$runtime/sys_darwin_amd64.s"
echo "BL $symbol(SB)" > "$runtime/sys_darwin_arm64.s"
touch "$CONFIGURATION_BUILD_DIR/libwg-go.a"
""".replace("__RUNTIME__", RUNTIME)


class BuildWireGuardGoBridgeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        derived = os.path.join(self.tmp, "Derived")
        self.products = os.path.join(derived, "Build", "Products", "Debug")
        self.temp = os.path.join(derived, "Build", "Intermediates.noindex", "BridgerTests")
        self.checkout = os.path.join(self.tmp, "external", "wireguard-apple", "Sources", "WireGuardKitGo")
        self.bin = os.path.join(self.tmp, "make-bin")
        self.go_bin = os.path.join(self.tmp, "go-bin")
        for path in (self.products, self.temp, self.checkout, self.bin, self.go_bin, os.path.join(self.tmp, "home")):
            os.makedirs(path)
        self.make_log = os.path.join(self.tmp, "make.log")
        self.write_executable(os.path.join(self.go_bin, "go"), GO_STUB)
        self.write_executable(os.path.join(self.bin, "make"), MAKE_STUB)
        self.env = {
            "SRCROOT": self.tmp,
            "BUILD_DIR": os.path.join(derived, "Build", "Products"),
            "CONFIGURATION_BUILD_DIR": self.products,
            "CONFIGURATION_TEMP_DIR": self.temp,
            "SDKROOT": os.path.join(self.tmp, "MacOSX.sdk"),
            "PLATFORM_NAME": "macosx",
            "GO_BIN_DIR": self.go_bin,
            "STUB_MAKE_LOG": self.make_log,
            "STUB_MAKE_MODE": "ok",
            "PATH": self.bin + os.pathsep + "/usr/bin" + os.pathsep + "/bin",
            "HOME": os.path.join(self.tmp, "home"),
        }

    @staticmethod
    def write_executable(path, body):
        with open(path, "w") as f:
            f.write(body)
        os.chmod(path, 0o755)

    def run_script(self):
        return subprocess.run(["bash", SCRIPT], env=self.env, capture_output=True, text=True, timeout=60)

    def assert_lock_released(self):
        self.assertFalse(os.path.exists(os.path.join(self.products, LOCK)))

    def assert_make_not_called(self):
        self.assertFalse(os.path.exists(self.make_log))

    def test_builds_bridge_with_the_requested_make_targets(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        with open(self.make_log) as f:
            self.assertEqual(f.read().split(), ["-C", self.checkout, "build", "version-header"])
        self.assertTrue(os.path.exists(os.path.join(self.products, "libwg-go.a")))

    def test_reports_go_version_and_platform(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("go1.19.13", result.stdout)
        self.assertIn("macosx", result.stdout)
        self.assert_lock_released()

    def test_requires_xcode_build_settings(self):
        del self.env["BUILD_DIR"]
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("BUILD_DIR", result.stderr)
        self.assert_make_not_called()

    def test_requires_the_vendored_bridge_sources(self):
        shutil.rmtree(self.checkout)
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("wireguard-apple", result.stderr)
        self.assert_make_not_called()

    def test_requires_a_go_toolchain(self):
        empty = os.path.join(self.tmp, "empty")
        os.makedirs(empty)
        self.env["GO_BIN_DIR"] = empty
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Go", result.stderr)
        self.assert_make_not_called()

    def test_an_empty_bin_dir_does_not_fall_back_to_the_go_on_path(self):
        other = os.path.join(self.tmp, "other")
        os.makedirs(other)
        self.write_executable(os.path.join(other, "go"), OTHER_GO_STUB)
        self.env["PATH"] = other + os.pathsep + self.bin + os.pathsep + "/usr/bin" + os.pathsep + "/bin"
        self.env["GO_BIN_DIR"] = os.path.join(self.tmp, "empty")
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("GO_BIN_DIR", result.stderr)
        self.assert_make_not_called()

    def test_prefers_the_requested_go_over_the_one_on_path(self):
        other = os.path.join(self.tmp, "other")
        os.makedirs(other)
        self.write_executable(os.path.join(other, "go"), OTHER_GO_STUB)
        self.env["PATH"] = other + os.pathsep + self.bin + os.pathsep + "/usr/bin" + os.pathsep + "/bin"
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("go1.19.13", result.stdout)
        self.assertNotIn("go1.99.0", result.stdout)

    def test_propagates_a_failed_bridge_build(self):
        self.env["STUB_MAKE_MODE"] = "fail"
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(os.path.exists(self.make_log))
        self.assert_lock_released()

    def test_rejects_an_unpatched_go_runtime(self):
        self.env["STUB_MAKE_MODE"] = "unpatched"
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("runtime patch", result.stderr)
        self.assert_lock_released()


if __name__ == "__main__":
    unittest.main()
