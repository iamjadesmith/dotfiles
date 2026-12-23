{
  ...
}:

let
  domain = "joejad.com";
  ssl = {
    useACMEHost = domain;
    forceSSL = true;
  };

  # Admin UIs for the network and hypervisor. Keep these names out of public DNS
  # and Cloudflare Tunnels: tunnel traffic would arrive from an allowed address.
  adminProxy =
    upstream:
    ssl
    // {
      extraConfig = ''
        allow 10.3.0.0/24; # mjolnir
        allow 10.26.27.0/24; # mini
        allow 10.0.25.0/24; # Proxmox
        allow 10.10.10.0/24; # WireGuard
        allow 100.64.0.0/10; # Tailscale
        allow fd3a:3dab:51b8:50::/64; # mjolnir
        allow fd3a:3dab:51b8:10::/64; # mini
        allow fd3a:3dab:51b8:60::/64; # Proxmox
        allow fd7a:115c:a1e0::/48; # Tailscale
        deny all;

        # Stream ISO and backup uploads, and keep idle consoles open.
        client_max_body_size 0;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
      '';
      locations."/" = {
        proxyPass = "https://${upstream}";
        proxyWebsockets = true;
      };
    };
in
{
  # Upstreams use fixed IPs: nginx resolves names only at startup, so a DNS hiccup
  # at boot would keep it from starting, and stale records would stay in rotation.
  services.nginx.virtualHosts = {
    "scrypted.${domain}" = ssl // {
      locations."/".proxyPass = "https://10.26.27.13:10443";
    };

    "ha.${domain}" = ssl // {
      locations."/" = {
        proxyPass = "http://10.26.27.2:8123";
        proxyWebsockets = true;
      };
    };

    "git.${domain}" = ssl // {
      extraConfig = ''
        client_max_body_size 512M;
      '';
      locations."/" = {
        proxyPass = "http://10.3.0.3:3000";
        proxyWebsockets = true;
      };
    };

    # OPNsense's WireGuard address: its firewall drops mjolnir on 10.3.0.1:10443.
    "opnsense.${domain}" = adminProxy "10.10.10.1:10443";
    # pve.joejad.lan and vostro.joejad.lan
    "proxmox.${domain}" = adminProxy "10.0.25.5:8006";
    "backup.${domain}" = adminProxy "10.0.25.8:8007";

    catchall = {
      serverName = "_";
      default = true;
      addSSL = true;
      useACMEHost = domain;
      locations."/".return = "404";
    };
  };
}
