## Installation

### 1. Install dependencies

On Arch Linux and Arch-based distributions such as CachyOS:

```bash
sudo pacman -S --needed bash nvidia-utils libnotify
```

The `runuser` command is provided by `util-linux`, which is normally already installed.

Make sure the NVIDIA driver is working and that this command returns a GPU temperature:

```bash
nvidia-smi --query-gpu=temperature.gpu --format=csv,noheader,nounits
```

### 2. Download the scripts

Clone the repository:

```bash
git clone YOUR_REPOSITORY_URL
cd YOUR_REPOSITORY_DIRECTORY
```

Replace the placeholders with your actual GitHub repository URL and directory name.

### 3. Make the scripts executable

```bash
chmod +x fan-control.sh fan-aggressive-toggle.sh
```

### 4. Configure your username

Open `fan-control.sh` and find:

```bash
NOTIFY_USER="alper"
```

Replace `alper` with the username of your Linux desktop account.

Save the file before continuing.

## Usage

### Start fan control

Run the main script with elevated privileges:

```bash
sudo ./fan-control.sh
```

The script will attempt to enable manual fan control and adjust its requests according to CPU and NVIDIA GPU temperatures.

Keep the terminal open while it runs.

### Switch between normal and aggressive modes

Open a second terminal in the project directory and run this command as your regular desktop user:

```bash
./fan-aggressive-toggle.sh
```

Run it again to switch back to normal mode.

Do **not** run the toggle script with `sudo`. The main script checks a flag under the configured user's runtime directory.

### Stop fan control

Press `Ctrl+C` in the terminal running `fan-control.sh`.

The script attempts to return fan control to automatic firmware management by writing `2` to `pwm1_enable`.

Check the fan behavior and temperatures after stopping.

## Troubleshooting

- **Permission denied:** Ensure the main script has the permissions required to write to the HP hwmon control files.
- **HP hwmon not found:** Your system may not expose the expected HP hwmon interface.
- **CPU sensor not found:** Verify that `k10temp` is available and exposes a `temp*_input` file.
- **NVIDIA temperature error:** Verify that the NVIDIA driver and `nvidia-smi` are working.
- **Aggressive mode does not change:** Ensure `NOTIFY_USER` matches the desktop account and run the toggle script as that account.
- **Automatic fan control is not restored:** Do not assume the cleanup ran after a forced kill, crash, or power loss. Check the system's fan behavior and use the laptop's normal firmware-managed cooling if anything looks abnormal.

## Important

This version requires a compatible HP hwmon interface and a working NVIDIA temperature query. Compatibility with every HP laptop is not guaranteed. Review the scripts before running them with elevated privileges.
