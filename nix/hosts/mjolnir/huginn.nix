{ config, inputs, lib, ... }:
let
  host = "huginn.joejad.com";
  secret = { sopsFile = ../../secrets/mjolnir/huginn.yaml; mode = "0400"; owner = "root"; };
  # Restricted initial allowlist, not a copy of the shared services VLANs.
  clients = [ "10.3.0.4/32" "100.75.167.33/32" "100.123.40.49/32" "100.80.128.77/32" ];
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
