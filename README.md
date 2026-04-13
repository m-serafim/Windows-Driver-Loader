# Driver Loader

Desktop app to install, start, stop, query and remove Windows kernel drivers (.sys).

PowerShell + Windows Forms. Dark UI. Runs as Administrator. Single portable .exe.

## Quick start

```
powershell -ExecutionPolicy Bypass -File DriverLoader.ps1
```

Or double-click `DriverLoader.bat`.

## Build .exe

```
build-exe.bat
```

Output: `DriverLoader.exe` (portable, no install needed). Requires the `ps2exe` PowerShell module (installed automatically by the build script).

## Operating modes

### Standard mode (default)

The classic SCM workflow. The driver service is registered, started, and persists in the registry until explicitly removed.

1. **Select** a `.sys` driver file
2. **Set** the service name (default: file name without extension)
3. **Load** — creates/reconfigures the service via `CreateService`/`ChangeServiceConfig` and starts it via `StartService`
4. **Ativar** — restarts the driver if stopped
5. **Desativar** — stops the driver, deletes the service, and cleans the registry key

Best for: drivers that need to survive across reboots or that are loaded once and kept running.

### Transient Service Mode

Designed for rapid load/unload testing cycles. After the driver is loaded successfully, the tool immediately:

1. Marks the service for deletion via `DeleteService`
2. Removes the registry key `HKLM\SYSTEM\CurrentControlSet\Services\<name>`
3. Optionally deletes the `.sys` file from disk (with retry if the handle is still held by the kernel)

The driver remains loaded and fully functional in memory. On unload, the tool first attempts a normal SCM stop; if the SCM entry is no longer available, it falls back to `NtUnloadDriver` (ntdll) after temporarily recreating the minimal registry key.

Activate this mode by checking **"Modo Transient (testes rápidos)"** on the file-selection screen. An additional checkbox **"Eliminar .sys após load"** becomes available.

Best for: dozens of load/unload cycles per day in a controlled test environment, keeping the system clean with zero accumulated registry entries or leftover `.sys` files.

> **Note:** In Transient mode the **Ativar** (restart) button is disabled because the SCM service entry no longer exists. To reload the driver, go through a full load cycle again.

## What it does

1. **Select** a `.sys` driver file
2. **Set** the service name (default: `MyDriver`)
3. **Ativar** — installs + starts the driver in one click
4. **Instalar** — registers the driver service via `sc.exe create`
5. **Iniciar** — loads it into the kernel via native SCM API (`StartService`)
6. **Parar** — stops the driver via native SCM API (`ControlService`)
7. **Estado** — queries current state via native SCM API (`QueryServiceStatusEx`)
8. **Remover** — stops and deletes the service and attempts registry key cleanup in `HKLM\\SYSTEM\\CurrentControlSet\\Services`

All actions require Administrator privileges.

## Notes about driver signing

This tool uses official Windows service loading APIs. Driver signature requirements are enforced by Windows kernel policy.

For development/testing of custom drivers, use supported options:

- Test-sign the driver and enable test mode (`bcdedit /set testsigning on`) in controlled lab environments.
- Use proper code signing/attestation for environments where test mode is not acceptable.

## Project structure

```
DriverLoader.ps1    Main app (PowerShell + WinForms GUI)
DriverLoader.bat    Dev launcher (runs .ps1 with bypass)
build-exe.bat       Builds single .exe via ps2exe
```

## License

MIT
