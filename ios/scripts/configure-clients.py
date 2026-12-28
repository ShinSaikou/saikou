"""Package only installed-app OAuth configuration for opted-in personal builds."""
import os
import pathlib
import plistlib

env = os.environ
output = pathlib.Path(env["TARGET_BUILD_DIR"]) / env["UNLOCALIZED_RESOURCES_FOLDER_PATH"] / "PersonalClients.plist"
output.unlink(missing_ok=True)
if env.get("SAIKOU_PERSONAL_BUILD") == "YES":
    properties = pathlib.Path(env["PROJECT_DIR"]).parent / "local.properties"
    keys = {}
    if properties.is_file():
        for line in properties.read_text().splitlines():
            key, _, value = line.partition("=")
            keys[key.strip()] = value.strip()
    clients = {}
    for service in ("drive", "mal", "anilist", "mangabaka", "comick"):
        value = env.get(f"SAIKOU_{service.upper()}_CLIENT_ID") or keys.get(f"saikou.{service}.client.id")
        if value:
            clients[service] = value
    secret = env.get("SAIKOU_DRIVE_CLIENT_SECRET") or keys.get("saikou.drive.client.secret")
    if secret and "drive" in clients:
        clients["secret"] = secret
    if clients:
        output.write_bytes(plistlib.dumps(clients, fmt=plistlib.FMT_BINARY))
