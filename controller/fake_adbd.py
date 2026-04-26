#!/usr/bin/env python3
from __future__ import annotations

import socket
import struct
import threading


ADB_VERSION = 0x01000000
MAX_DATA = 256 * 1024


def adb_cmd(name: str) -> int:
    return struct.unpack("<I", name.encode("ascii"))[0]


CNXN = adb_cmd("CNXN")
OPEN = adb_cmd("OPEN")
OKAY = adb_cmd("OKAY")
CLSE = adb_cmd("CLSE")
WRTE = adb_cmd("WRTE")


def checksum(data: bytes) -> int:
    return sum(data) & 0xFFFFFFFF


def pack(command: int, arg0: int, arg1: int, data: bytes = b"") -> bytes:
    return struct.pack("<IIIIII", command, arg0, arg1, len(data), checksum(data), command ^ 0xFFFFFFFF) + data


def read_exact(conn: socket.socket, size: int) -> bytes:
    data = bytearray()
    while len(data) < size:
        chunk = conn.recv(size - len(data))
        if not chunk:
            raise EOFError("socket closed")
        data.extend(chunk)
    return bytes(data)


def read_packet(conn: socket.socket) -> tuple[int, int, int, bytes]:
    header = read_exact(conn, 24)
    command, arg0, arg1, length, data_checksum, magic = struct.unpack("<IIIIII", header)
    if magic != (command ^ 0xFFFFFFFF):
        raise ValueError("bad adb packet magic")
    data = read_exact(conn, length) if length else b""
    if checksum(data) != data_checksum:
        raise ValueError("bad adb packet checksum")
    return command, arg0, arg1, data


def write_packet(conn: socket.socket, command: int, arg0: int, arg1: int, data: bytes = b"") -> None:
    conn.sendall(pack(command, arg0, arg1, data))


def command_output(service: str) -> bytes:
    command = service.rstrip("\0")
    if ":" in command:
        command = command.split(":", 1)[1]
    if command.startswith("getprop sys.boot_completed"):
        return b"1\n"
    if command.startswith("getprop ro.product.model"):
        return b"DeviceFarm Fake ADBD\n"
    if command.startswith("getprop ro.product.device"):
        return b"device_farm_fake\n"
    if command.startswith("getprop ro.product.name"):
        return b"device_farm_poc\n"
    if command.startswith("getprop"):
        return (
            b"[ro.product.model]: [DeviceFarm Fake ADBD]\n"
            b"[ro.product.device]: [device_farm_fake]\n"
            b"[sys.boot_completed]: [1]\n"
        )
    if command.startswith("id"):
        return b"uid=2000(shell) gid=2000(shell) groups=2000(shell)\n"
    if command.startswith("uname"):
        return b"Linux device-farm-fake-adbd 6.12.72 #1 SMP aarch64\n"
    return f"fake-adbd: executed {command}\n".encode()


def handle(conn: socket.socket, addr: tuple[str, int]) -> None:
    with conn:
        local_id = 1
        while True:
            try:
                command, arg0, arg1, data = read_packet(conn)
            except EOFError:
                return
            if command == CNXN:
                banner = (
                    "device::ro.product.name=device_farm_poc;"
                    "ro.product.model=DeviceFarm Fake ADBD;"
                    "ro.product.device=device_farm_fake;"
                    "features=cmd,stat_v2"
                ).encode()
                write_packet(conn, CNXN, ADB_VERSION, MAX_DATA, banner)
            elif command == OPEN:
                remote_id = arg0
                service = data.decode("utf-8", errors="replace")
                this_id = local_id
                local_id += 1
                write_packet(conn, OKAY, this_id, remote_id)
                output = command_output(service)
                if output:
                    write_packet(conn, WRTE, this_id, remote_id, output)
                    command2, arg02, arg12, _ = read_packet(conn)
                    if command2 == OKAY:
                        pass
                write_packet(conn, CLSE, this_id, remote_id)
            elif command == OKAY:
                continue
            elif command == CLSE:
                continue


def serve() -> None:
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", 5555))
    server.listen(50)
    print("fake-adbd listening on 127.0.0.1:5555", flush=True)
    while True:
        conn, addr = server.accept()
        threading.Thread(target=handle, args=(conn, addr), daemon=True).start()


if __name__ == "__main__":
    serve()
