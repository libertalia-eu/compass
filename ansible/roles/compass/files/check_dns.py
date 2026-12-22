"""Check that each name points to the server and nowhere else, before Let's Encrypt asks for a certificate (issue #59).

Usage: check_dns.py <public IPv4> <public IPv6 or ""> <name>...
Each name must have exactly the A record of the IPv4. With an IPv6 it must have exactly its AAAA record; without one it must
have no AAAA record, as Let's Encrypt prefers AAAA and the server would not answer there. Exit 1 with one line per problem.
"""
import ipaddress
import socket
import sys

# A resolver with DNS64 makes up AAAA records for IPv4-only names in this prefix (RFC 6052); they are not in the zone.
DNS64 = ipaddress.ip_network("64:ff9b::/96")


def records(name, family):
    try:
        found = {ipaddress.ip_address(a[4][0].split("%")[0]) for a in socket.getaddrinfo(name, None, family)}
    except socket.gaierror:
        return set()
    return {a for a in found if a.version == 4 or a not in DNS64}


def show(addresses):
    return ", ".join(sorted(map(str, addresses))) or "none"


def problems(ipv4, ipv6, names):
    want_a = {ipaddress.IPv4Address(ipv4)}
    want_aaaa = {ipaddress.IPv6Address(ipv6)} if ipv6 else set()
    for name in names:
        a, aaaa = records(name, socket.AF_INET), records(name, socket.AF_INET6)
        if a != want_a:
            yield f"{name}: A records {show(a)}, expected {show(want_a)} (compass_public_ip)"
        if aaaa != want_aaaa:
            hint = "compass_public_ipv6" if ipv6 else "no AAAA record without compass_public_ipv6"
            yield f"{name}: AAAA records {show(aaaa)}, expected {show(want_aaaa)} ({hint})"


def main(argv):
    try:
        found = list(problems(argv[1], argv[2], argv[3:]))
    except ValueError as error:
        found = [f"compass_public_ip or compass_public_ipv6 is not a valid address: {error}"]
    if found:
        print("\n".join(found))
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
