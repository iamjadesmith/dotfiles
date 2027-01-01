{ ... }:
{
  services.nginx.virtualHosts."hermes.joejad.com" = {
    onlySSL = true;
    useACMEHost = "joejad.com";
    extraConfig = "access_log off;";
    locations."/" = {
      proxyPass = "http://127.0.0.1:19120";
      proxyWebsockets = true;
      recommendedProxySettings = false;
      extraConfig = ''
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $remote_addr;
        proxy_set_header X-Forwarded-Host $host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Server $hostname;
        proxy_set_header Forwarded "";
        proxy_buffering off;
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
        client_max_body_size 100m;
      '';
    };
  };
}
