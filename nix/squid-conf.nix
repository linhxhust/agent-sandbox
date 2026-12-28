# Config of ai-proxy, the only way from the sandbox to the internet.
{ lib, config }:
''
  acl SSL_ports port 443
  acl Safe_ports port 80 443
  acl CONNECT method CONNECT

  # Private and internal destinations: host network, other containers, cloud metadata
  acl to_localnet dst 0.0.0.0/8 127.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10 ::1 fc00::/7 fe80::/10
  http_access deny to_localnet
  http_access deny !Safe_ports
  http_access deny CONNECT !SSL_ports

  ${lib.concatMapStringsSep "\n" (
    domain: "acl allowed_domains dstdomain ${domain}"
  ) config.allowedDomains}
  http_access allow allowed_domains
  http_access deny all

  http_port 3128
  dns_nameservers 1.1.1.1 1.0.0.1
  cache deny all

  # Shown by `agent-sandbox proxy-logs`
  access_log stdio:/dev/stdout
  cache_log stdio:/dev/stderr
  pid_filename none
  shutdown_lifetime 1 seconds
''
