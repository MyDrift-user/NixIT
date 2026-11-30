# Tolundo (WD Group production, demo.wdc.gmbh for now): the repo's own compose stack from deploy/prod
# (db, roles, server, web, office, drawio), built on this host. docs/deploy.md in the repo is the manual.
#
# Code: /opt/tolundo, a git clone shipped as a bundle (the repo is local only, not on GitHub).
# Update: new bundle, `git -C /opt/tolundo pull <bundle> main`, `systemctl reload tolundo`.
# Secret: sops tolundo/env is deploy/prod/.env (linked there; COMPOSE_PROJECT_NAME=tolundo).
# Pangolin: resource 73 demo.wdc.gmbh points at this host's site (27) by hand, SSO owner only;
# no blueprint, so newt does not touch its policy.
# Backup: nightly backup.sh (pg_dump + files) to the MDL NAS /volume1/MDL/tolundo, 14 days.
{ config, pkgs, ... }:
let
  dir = "/opt/tolundo/deploy/prod";
  docker = "${config.virtualisation.docker.package}/bin/docker";
  backupDir = "/mnt/nas-tolundo";
  path = [ config.virtualisation.docker.package pkgs.coreutils pkgs.findutils pkgs.git pkgs.gzip pkgs.util-linux ];
in {
  sops.secrets."tolundo/env" = {
    sopsFile = ../../../secrets/common.yaml;
    restartUnits = [ "tolundo.service" ];
  };

  # compose reads .env from its folder; backup.sh and restore.sh run there too.
  systemd.tmpfiles.rules = [
    "d /opt/tolundo 0750 root root -"
    "L+ ${dir}/.env - - - - ${config.sops.secrets."tolundo/env".path}"
  ];

  systemd.services.tolundo = {
    after = [ "docker.service" "network-online.target" ];
    requires = [ "docker.service" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    inherit path;
    reloadIfChanged = true;
    unitConfig.ConditionPathExists = "${dir}/compose.yml";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "1h";   # the first start builds the Rust server and the Angular app
      WorkingDirectory = dir;
      ExecStart = "${docker} compose up -d --build --remove-orphans";
      ExecReload = "${docker} compose up -d --build --remove-orphans";
      ExecStop = "${docker} compose down";
    };
  };

  # The images are built here; the fleet-wide prune would drop them while the stack is down.
  virtualisation.docker.autoPrune.enable = pkgs.lib.mkForce false;

  systemd.services.tolundo-backup = {
    after = [ "tolundo.service" ];
    inherit path;
    serviceConfig = {
      Type = "oneshot";
      Environment = "KEEP_DAYS=14";
      ExecCondition = "${pkgs.util-linux}/bin/mountpoint -q ${backupDir}";
      ExecStart = "${pkgs.bash}/bin/sh ${dir}/backup.sh ${backupDir}";
    };
  };
  systemd.timers.tolundo-backup = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "*-*-* 02:30"; Persistent = true; };
  };
}
