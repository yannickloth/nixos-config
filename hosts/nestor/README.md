# Nestor: NixOS guest on the Synology DS718+

DSM stays the storage owner of the NAS (SHR, btrfs snapshots, Hyper Backup,
its own Tailscale package). The guest is the fleet's declarative services
box — first tenant: the LLM monitoring stack, so no inference host spends
RAM on Prometheus/Grafana.

## Sizing (DSM Virtual Machine Manager)

- 2 vCPU (Celeron J3455 has 4), **2 GB RAM**, 20 GB virtio disk, UEFI.
  The whole stack (Prometheus + Grafana + json exporter) idles around
  250–450 MB.
- NIC: virtio. The guest gets a tailnet identity via
  `services.tailscale`; Tailscale on DSM itself keeps working independently.

## Install (once)

1. Create the VM in VMM, mount the NixOS 26.05 minimal ISO, boot the
   installer.
2. Partition (UEFI): one ext4 root labelled `nixos` plus an ESP labelled
   `ESP` (e.g. `mkfs.ext4 -L nixos /dev/vda2`, `mkfs.vfat -n ESP /dev/vda1`).
   This matches `hardware-configuration.nix`; if you choose another layout,
   regenerate that file after install.
3. From a fleet host with this repo:

   ```sh
   nix run nixpkgs#nixos-anywhere -- \
     --flake /home/nicky/code/nixos-config#nestor \
     --target-host nicky@<vm-ip-or-tailnet-name>
   ```

   nicky has passwordless sudo on this host (see nestor.nix) and key
   login, which is what nixos-anywhere needs.
4. Bring the guest onto the tailnet — the scrape targets are reached as
   `server-nike` over Tailscale (MagicDNS):

   ```sh
   ssh nicky@<vm-ip> sudo tailscale up
   ```
5. On the guest, regenerate the hardware profile and commit it:

   ```sh
   nixos-generate-config --show-hardware-config \
     > /home/nicky/code/nixos-config/hosts/nestor/hardware-configuration.nix
   ```

6. `nixos-rebuild switch --flake /home/nicky/code/nixos-config#nestor`.

After that the box is managed exactly like the other fleet hosts
(`sudo nixos-rebuild switch --flake ./#nestor` from a checkout).

## URLs

- Grafana: `http://nestor:3000` (admin/admin, forced reset at first login;
  LAN + tailnet only via `privateNetRules`)
- Prometheus: `http://nestor:9090` (same scope)

## Scrape phases

| Source | Where | Status |
|---|---|---|
| qwen4-fast llama.cpp `:8082/metrics` | native Prometheus text | **on** (`--metrics` already set in packages/qwen4-fast/home.nix) |
| Strata `:8080/metrics` | JSON via json exporter (:7979) | toggle `services.monitoring.prometheus.scrapeStrata` once the mapping in `services/monitoring/exporters/strata-json.yml` is confirmed on live data |
| LiteLLM `:4000/metrics` | native after `callbacks: ["prometheus"]` | **deliberately deferred**: enable the callback in `services/litellm-proxy.nix` only after this stack is confirmed working, then toggle `scrapeLiteLLM` |

server-nike's nftables `privateNetRules` already accept tailnet+LAN sources
on 8080/8082/4000, so the guest needs no firewall changes on nike.

## Notes

- No agenix on this host yet: the Strata scrape uses the literal default
  key `strata` (not a secret). When LiteLLM's `/metrics` turns out to need
  the master key, add the agenix machinery (`ssh-keys/hosts/nestor`,
  `secrets.nix` recipient, `services/host-age.nix` pattern) and put a
  bearer-token file next to the scrape config.
- TSDB data is expendable; nothing on this guest is backed up.
