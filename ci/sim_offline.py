"""Simulate unavailable networking in the disposable Godot simulator build only."""
from pathlib import Path
import sys


def patch(source, declaration, failure):
    text = source.read_text(encoding="utf8")
    if text.count(declaration) != 1 or text.count("#include <netdb.h>") != 1:
        raise RuntimeError(f"Unexpected Godot source layout: {source.name}")
    text = text.replace("#include <netdb.h>", "#include <netdb.h>\n#include <stdlib.h>")
    text = text.replace(declaration, declaration + '\n\tif (::getenv("DONER_QA")) { ' + failure + ' }')
    source.write_text(text, encoding="utf8")
    print("Installed simulator-only offline check in", source.name)


if __name__ == "__main__":
    drivers = Path(sys.argv[1]) / "drivers" / "unix"
    patch(drivers / "net_socket_unix.cpp",
          "Error NetSocketUnix::_inet_open(Type p_sock_type, IP::Type &r_ip_type) {",
          "return ERR_UNAUTHORIZED;")
    patch(drivers / "ip_unix.cpp",
          "void IPUnix::_resolve_hostname(List<IPAddress> &r_addresses, const String &p_hostname, Type p_type) const {",
          "return;")
