import ipaddress
import json
import re
import sys

LOCAL = [ipaddress.ip_address("127.0.0.1"), ipaddress.ip_address("::1")]


def allows_local(key, addresses):
    if key not in ("clientSource", "serverAddress"):
        sys.exit(f"{key} is not clientSource or serverAddress")
    if not isinstance(addresses, list):
        sys.exit(f"{key} is not a list")
    networks = []
    for address in addresses:
        try:
            if not re.fullmatch(r"[0-9a-fA-F.:]+(/[0-9]+)?", address):
                raise ValueError
            networks.append(ipaddress.ip_network(address, strict=False))
        except (TypeError, ValueError):
            sys.exit(f"{address!r} is not an IP address or a range such as 10.0.0.0/8")
    return any(ip in network for ip in LOCAL for network in networks)


matches = []
for restriction in json.loads(sys.argv[1]):
    if not isinstance(restriction, dict) or not restriction:
        sys.exit(f"{restriction} does not set clientSource or serverAddress")
    matches.append(all([allows_local(*item) for item in restriction.items()]))
if matches and not any(matches):
    sys.exit("no restriction allows 127.0.0.1, where the role logs in from")
