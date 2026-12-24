import ipaddress
import json
import re
import sys

LOGIN = ipaddress.ip_address("127.0.0.1")


def allows_login(key, addresses):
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
    return any(LOGIN in network for network in networks)


restrictions = json.loads(sys.argv[1])
if not isinstance(restrictions, list):
    sys.exit("authentication_restrictions is not a list")
matches = []
for restriction in restrictions:
    if not isinstance(restriction, dict) or not restriction:
        sys.exit(f"{restriction!r} does not set clientSource or serverAddress")
    matches.append(all([allows_login(*item) for item in restriction.items()]))
if matches and not any(matches):
    sys.exit(f"no restriction allows {LOGIN}, where the role logs in from")
