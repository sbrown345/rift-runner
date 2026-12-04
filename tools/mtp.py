#!/usr/bin/python3
"""Small libmtp front end for the fenix.
  mtp.py ls <folder id>
  mtp.py find <name> [<name> ...]     resolve a path under storage root, print the id
  mtp.py get <object id> <out path>
  mtp.py put <local path> <folder id> <name>
  mtp.py del <object id>
"""
import ctypes as C
import os
import sys

import glob

# libmtp comes from nix and a garbage collection can remove it. Get it back with
#   nix build nixpkgs#libmtp --no-link
LIBS = sorted(glob.glob("/nix/store/*-libmtp-*/lib/libmtp.9.dylib"))
if not LIBS:
    sys.exit("libmtp is not in the nix store: run  nix build nixpkgs#libmtp --no-link")
LIB = LIBS[-1]
STORAGE = 0x00020001


class File(C.Structure):
    pass


File._fields_ = [
    ("item_id", C.c_uint32),
    ("parent_id", C.c_uint32),
    ("storage_id", C.c_uint32),
    ("filename", C.c_char_p),
    ("filesize", C.c_uint64),
    ("modificationdate", C.c_long),
    ("filetype", C.c_int),
    ("next", C.POINTER(File)),
]

m = C.CDLL(LIB)
m.LIBMTP_Open_Raw_Device_Uncached.restype = C.c_void_p
m.LIBMTP_Open_Raw_Device_Uncached.argtypes = [C.c_void_p]
m.LIBMTP_Get_Files_And_Folders.restype = C.POINTER(File)
m.LIBMTP_Get_Files_And_Folders.argtypes = [C.c_void_p, C.c_uint32, C.c_uint32]
m.LIBMTP_Get_File_To_File.argtypes = [C.c_void_p, C.c_uint32, C.c_char_p, C.c_void_p, C.c_void_p]
m.LIBMTP_Send_File_From_File.argtypes = [C.c_void_p, C.c_char_p, C.POINTER(File), C.c_void_p, C.c_void_p]
m.LIBMTP_Delete_Object.argtypes = [C.c_void_p, C.c_uint32]
m.LIBMTP_new_file_t.restype = C.POINTER(File)
m.LIBMTP_Release_Device.argtypes = [C.c_void_p]
m.LIBMTP_Dump_Errorstack.argtypes = [C.c_void_p]
libc = C.CDLL(None)
libc.strdup.restype = C.c_void_p
libc.strdup.argtypes = [C.c_char_p]


def ls(dev, parent):
    out = []
    f = m.LIBMTP_Get_Files_And_Folders(dev, STORAGE, parent)
    while f:
        c = f.contents
        out.append((c.item_id, c.filename.decode(), c.filesize, c.filetype))
        f = c.next
    return out


def main():
    a = sys.argv[1:]
    m.LIBMTP_Init()
    raw = C.c_void_p()
    n = C.c_int(0)
    m.LIBMTP_Detect_Raw_Devices(C.byref(raw), C.byref(n))
    dev = m.LIBMTP_Open_Raw_Device_Uncached(raw) if n.value > 0 else None
    if not dev:
        print("no MTP device")
        return 2
    rc = 0
    try:
        if a[0] == "ls":
            for i, n, s, t in ls(dev, int(a[1])):
                print(i, n, s, t)
        elif a[0] == "find":
            cur = 0xFFFFFFFF
            for name in a[1:]:
                hit = [i for i, n, s, t in ls(dev, cur) if n.lower() == name.lower()]
                if not hit:
                    print("missing", name)
                    return 3
                cur = hit[0]
            print(cur)
        elif a[0] == "get":
            rc = m.LIBMTP_Get_File_To_File(dev, int(a[1]), a[2].encode(), None, None)
        elif a[0] == "put":
            f = m.LIBMTP_new_file_t()
            f.contents.filename = C.cast(libc.strdup(a[3].encode()), C.c_char_p)
            f.contents.filesize = os.path.getsize(a[1])
            f.contents.parent_id = int(a[2])
            f.contents.storage_id = STORAGE
            f.contents.filetype = 44
            rc = m.LIBMTP_Send_File_From_File(dev, a[1].encode(), f, None, None)
            print("sent id", f.contents.item_id)
        elif a[0] == "del":
            rc = m.LIBMTP_Delete_Object(dev, int(a[1]))
        if rc != 0:
            m.LIBMTP_Dump_Errorstack(dev)
            print("failed", rc)
    finally:
        m.LIBMTP_Release_Device(dev)
    return rc


sys.exit(main())
