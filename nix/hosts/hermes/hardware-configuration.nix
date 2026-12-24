{
  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_scsi"
    "sd_mod"
    "xhci_pci"
    "ahci"
  ];
  nixpkgs.hostPlatform = "x86_64-linux";
}
