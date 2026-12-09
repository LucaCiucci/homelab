# My Home Server configuration

This subdirectory contains the services used on my Raspberry Pi 4b home server.

Main services:
- Gitolite
- Samba
- Vaultwarden
- Glances
- USB/IP for sharing selected USB devices
- restic server
- Caddy to glue everything together

## Testing locally

To test it locally::
```bash
./setup_test_env.bash
```
Then, I can run the services with:
```bash
docker compose up
```

## Deploying to the Raspberry Pi

> [!IMPORTANT]
> Additional setup is required, see the [Raspberry setup](#raspberry-setup) section below.

To deploy the services to the Raspberry Pi, I set:
```bash
docker compose down
git pull --rebase
docker compose up -d
```

## Backups

The [`snapshot.sh`](./snapshot.sh) script can be used to create safe snapshots of the data. These should then be synced externally with a restic.

To delete old snapshots, use [`delete_snapshots.nu`](./delete_snapshots.nu).

## Raspberry setup

This configuration expects a `btrfs` mounted at `/media/luca/rpi-data`, with the
subvolumes listed in [`.env.raspberry`](.env.raspberry) created. Snapshots will be
saved in `/media/luca/rpi-data/.snapshots`.

### WiFi setup

The Raspberry Pi Imager Wi-Fi profile is stored in `/etc/netplan/` and uses
NetworkManager as its renderer. The other saved networks can be restored from
their old NetworkManager profiles; they do not need to be translated to YAML.

Assuming the old `.nmconnection` files are in `~/old/`, restore them with root
ownership and restricted permissions. Skip the network already created by the
Imager to avoid a duplicate profile:
```bash
cd ~
for profile in old/*.nmconnection; do
  [ "$(basename "$profile")" = 'TIM-04840464_5G_EXT.nmconnection' ] && continue
  sudo install -o root -g root -m 600 "$profile" /etc/NetworkManager/system-connections/
done
sudo nmcli connection reload
nmcli -f NAME,UUID,TYPE,DEVICE connection show
```

The restored profiles retain their autoconnect priorities. Set the Imager
profile's priority to match its old profile (101), using the UUID shown by
`nmcli` if it differs after a reinstall:

```bash
sudo nmcli connection modify 01e35d23-125c-3d4a-a125-ecb59bb2bc62 \
  connection.autoconnect-priority 101
```

NetworkManager saved this setting to the profile's Netplan YAML as
`connection.autoconnect-priority` under `networkmanager.passthrough`. Higher
priorities are preferred when autoconnecting. The configured priorities are:
`Luca` 102; `PosteMobile-35852391` and `TIM-04840464_5G_EXT` 101;
`GEAWARE_LAB` and `TIM-04840464` 100; and `GEAWARE` 99.

Check the saved priorities with:

```bash
for uuid in $(nmcli -g UUID,TYPE connection show | awk -F: '$2 == "802-11-wireless" {print $1}'); do
  nmcli -g connection.id,connection.autoconnect-priority connection show "$uuid" |
    paste -sd ' ' -
done
```

The profiles contain Wi-Fi passwords, so keep backups private. When connected
remotely, avoid restarting NetworkManager or applying Netplan without another
way to access the Pi.

### Configure etckeeper

```bash
sudo apt update
sudo apt install etckeeper
sudo etckeeper init
sudo git -C /etc status
sudo git -C /etc log --oneline -5
```

### Setup tailscale access

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
```

### USB/IP

The `usbip` Compose service shares selected USB devices over the network. It
uses the Pi's kernel USB/IP driver and needs privileged access to the host and a
writable `/sys` mount. Devices are selected manually; the service does not
automatically export everything plugged into the Pi.

On the Pi, check that the host driver is available and load it at boot:

```bash
sudo modprobe usbip-host
echo usbip-host | sudo tee /etc/modules-load.d/usbip.conf
```

If `modprobe` fails, the running kernel needs USB/IP host support before the
service can work. Installing the `usbip` tools on the host is not required: the
container provides them.

USB/IP has no built-in authentication or authorization. The service defaults
to listening on `127.0.0.1` only. To allow trusted Tailscale clients, set
`USBIP_BIND_ADDRESS` in the Compose `.env` file to the Pi's Tailscale IPv4
address (find it with `tailscale ip -4`), then start the service:

```bash
docker compose up -d --build usbip
```

Use Tailscale access controls to limit which clients can reach port 3240, and do
not expose it to the public internet. If the Tailscale address changes, update
`.env` and recreate the container. Docker-published ports may bypass normal
host firewall rules.

List devices and bind only the device to share, replacing `1-2` with its bus ID:

```bash
docker compose exec usbip usbip list --local
docker compose exec usbip usbip bind --busid=1-2
```

Binding transfers the device away from its normal host driver. Do not bind the
Pi's storage, boot device, or other devices it needs. Bus IDs may change after a
reboot or reconnect; check the list again and rebind as needed. Binding is not
automatically restored by this service.

On a Linux client with USB/IP tools and the `vhci-hcd` kernel module installed,
list and attach the device using the Pi's Tailscale address and the exported bus
ID:

```bash
sudo modprobe vhci-hcd
usbip list --remote=PI_TAILSCALE_IP
sudo usbip attach --remote=PI_TAILSCALE_IP --busid=1-2
```

Use `usbip port` on the client to find the assigned port, then
`sudo usbip detach --port=PORT` to disconnect it. To return the device to the
Pi, run `docker compose exec usbip usbip unbind --busid=1-2` on the Pi.

### Creating the btrfs subvolumes

Install btrfs-progs if not already installed:
```bash
sudo apt install btrfs-progs
```

To create the subvolumes, I run:
```bash
cd /media/luca/rpi-data
sudo btrfs subvolume create @gitolite
sudo btrfs subvolume create @vaultwarden
# ...
```
The full list of subvolumes to be created is in [`.env.raspberry`](.env.raspberry).

### Setup disk mount

First, [install docker](https://docs.docker.com/engine/install/debian/).

During the boot, docker could start the services before the disk is mounted, causing them to see an empty directory instead of the data. To avoid this, we have to ensure that the disk is mounted before docker starts.

To do this, we first find the UUID of the disk with:
```bash
lsblk -o NAME,FSTYPE,UUID,LABEL,MOUNTPOINTS
```
Then, we edit the `/etc/fstab` file to add the following line:
```bash
UUID=THE_DISK_UUID /mnt/rpi-data btrfs defaults,nofail,noatime 0 2
```
Note that we have to add the `nofail` option to avoid booting issues if the disk is not present, and the `noatime` should help with performance and disk wear.

Systemd will create a mount unit for this named `mnt-rpi\x2ddata.mount`, which we can use to make docker wait. So add a systemd override for the docker service with:
```bash
sudo systemctl edit docker.service
```
And add the following content:
```ini
[Unit]
After=mnt-rpi\x2ddata.mount
Requires=mnt-rpi\x2ddata.mount
```
This will ensure that docker starts only after the disk is mounted, and if the disk fails to mount, docker will not start at all. `sudo systemctl daemon-reload` to apply the changes.

Now, there are 3 possible scenarios in the future:
1. If the disk is present and mounts successfully, docker will start as normal.
2. If the disk is not present, or fails to mount, docker will not start, and we will see an error in the logs about the missing mount (`journalctl -u docker.service`).
3. If the `/etc/fstab` entry is removed, docker will refuse to start because of `Requires=mnt-rpi\x2ddata.mount`, and we will see an error in the logs about the missing mount (`journalctl -u docker.service`).

So for scenario (2) and (3), we can undo it by removing the `/etc/fstab` entry and the systemd override:
```bash
sudo rm /etc/systemd/system/docker.service.d/override.conf
sudo systemctl daemon-reload
```

Some more info [here](https://share.google/aimode/4LYaipL1ZgDTPXt0y).

### Creating the samba password files

Add the necessary password files in [`samba/pwd/`](./samba/pwd/), see [the readme](./samba/pwd/README.md) for more details.
