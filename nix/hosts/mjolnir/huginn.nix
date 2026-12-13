{ config, inputs, lib, ... }:
let
  host = "huginn.joejad.com";
  secret = { sopsFile = ../../secrets/mjolnir/huginn.yaml; mode = "0400"; owner = "root"; };
  # OPNsense controls routed LAN access; Tailscale policy controls tailnet access.
  clients = [ "0.0.0.0/0" "::/0" ];
in {
  imports = [ inputs.huginn.nixosModules.default ];
  sops.secrets = {
    huginn_password_hash = secret;
    hermes_api_key = secret;
    huginn_vapid_private_key = secret;
  };
  services.huginn = {
    enable = true;
    agent = "hermes";
    push = {
      vapidPrivateKeyFile = config.sops.secrets.huginn_vapid_private_key.path;
      subject = "https://huginn.joejad.com";
    };
    publicOrigin = "https://${host}";
    passwordHashFile = config.sops.secrets.huginn_password_hash.path;
    hermes = {
      url = "http://127.0.0.1:18642";
      loopbackTunnel = true;
      apiKeyFile = config.sops.secrets.hermes_api_key.path;
    };
    nginx = { enable = true; virtualHost = host; allowedClientCidrs = clients; };
  };
  services.nginx.virtualHosts.${host} = {
    onlySSL = true;
    useACMEHost = "joejad.com";
    extraConfig = lib.mkAfter "access_log off;";
  };
}
