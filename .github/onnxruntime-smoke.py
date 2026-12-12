#!/usr/bin/env python3
"""Smoke-test an onnxruntime-<version>-<tag>.tar.xz from common/build-onnxruntime.sh.

Usage: onnxruntime-smoke.py <archive> <version>

Checks the archive layout the consumers rely on (include/, lib/, LICENSE,
ThirdPartyNotices.txt, the per-platform library names), then loads the library
with ctypes and calls OrtGetApiBase()->GetVersionString() and GetApi(1). Must
run under a Python of the library's architecture (on Apple silicon, an x86_64
dylib needs `arch -x86_64 python3`). On Windows it also lists the DLL's imports.
"""
import ctypes
import os
import struct
import sys
import tarfile
import tempfile


def pe_imports(path):
    """Names of the DLLs a PE file imports (no pefile/dumpbin on the runners)."""
    data = open(path, "rb").read()
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    nsec = struct.unpack_from("<H", data, pe + 6)[0]
    opt_size = struct.unpack_from("<H", data, pe + 20)[0]
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    ddir = opt + (112 if magic == 0x20B else 96)
    imp_rva = struct.unpack_from("<I", data, ddir + 8)[0]
    secs = []
    for i in range(nsec):
        s = opt + opt_size + 40 * i
        vsize, va, rsize, raw = struct.unpack_from("<IIII", data, s + 8)
        secs.append((va, max(vsize, rsize), raw))

    def off(rva):
        for va, size, raw in secs:
            if va <= rva < va + size:
                return raw + rva - va
        raise ValueError(hex(rva))

    names, d = [], off(imp_rva)
    while True:
        name_rva = struct.unpack_from("<I", data, d + 12)[0]
        if name_rva == 0:
            break
        o = off(name_rva)
        names.append(data[o:data.index(b"\0", o)].decode())
        d += 20
    return names


def main():
    archive, version = sys.argv[1], sys.argv[2]
    print(f"{os.path.basename(archive)}: {os.path.getsize(archive) / 1e6:.1f} MB")
    # Not a TemporaryDirectory: Windows cannot delete the DLL while it is
    # loaded, and the runner's temp dir is discarded anyway.
    d = tempfile.mkdtemp()
    with tarfile.open(archive) as t:
        if hasattr(tarfile, "data_filter"):
            t.extractall(d, filter="data")
        else:
            t.extractall(d)
    for f in ("LICENSE", "ThirdPartyNotices.txt", "include/onnxruntime_c_api.h",
              "include/onnxruntime_cxx_api.h", "include/cpu_provider_factory.h"):
        assert os.path.isfile(os.path.join(d, f)), f"missing {f}"
    with open(os.path.join(d, "VERSION_NUMBER")) as f:
        assert f.read() == version + "\n", "VERSION_NUMBER"
    lib = os.path.join(d, "lib")
    print("lib/:", sorted(os.listdir(lib)))
    print("include/:", sorted(os.listdir(os.path.join(d, "include"))))
    if sys.platform == "darwin":
        real = f"libonnxruntime.{version}.dylib"
        links = {"libonnxruntime.1.dylib": real, "libonnxruntime.dylib": real}
        load = "libonnxruntime.1.dylib"
    elif sys.platform == "win32":
        real, links, load = "onnxruntime.dll", {}, "onnxruntime.dll"
        assert os.path.isfile(os.path.join(lib, "onnxruntime.lib")), "missing onnxruntime.lib"
    else:
        real = f"libonnxruntime.so.{version}"
        links = {"libonnxruntime.so.1": real, "libonnxruntime.so": "libonnxruntime.so.1"}
        load = "libonnxruntime.so.1"
    assert os.path.isfile(os.path.join(lib, real)) and not os.path.islink(os.path.join(lib, real)), real
    for name, target in links.items():
        assert os.readlink(os.path.join(lib, name)) == target, f"{name} -> {target}"
    size = os.path.getsize(os.path.join(lib, real))
    print(f"{real}: {size / 1e6:.1f} MB")
    if sys.platform == "win32":
        print("imports:", ", ".join(pe_imports(os.path.join(lib, real))))

    ort = ctypes.CDLL(os.path.join(lib, load))

    class OrtApiBase(ctypes.Structure):
        _fields_ = [("GetApi", ctypes.CFUNCTYPE(ctypes.c_void_p, ctypes.c_uint32)),
                    ("GetVersionString", ctypes.CFUNCTYPE(ctypes.c_char_p))]

    ort.OrtGetApiBase.restype = ctypes.POINTER(OrtApiBase)
    base = ort.OrtGetApiBase().contents
    got = base.GetVersionString().decode()
    print("OrtGetApiBase()->GetVersionString():", got)
    assert got == version, f"version {got} != {version}"
    assert base.GetApi(1), "GetApi(1) returned NULL"
    if sys.platform == "darwin":
        # Consumers (sherpa-plugins) link the CoreML EP's factory by name.
        assert hasattr(ort, "OrtSessionOptionsAppendExecutionProvider_CoreML"), "no CoreML EP"
        print("OrtSessionOptionsAppendExecutionProvider_CoreML: exported")
    print("smoke test OK")


if __name__ == "__main__":
    main()
