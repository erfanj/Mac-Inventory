"""Takes the attachments out of a test report and gives them names that people can read."""
import json, os, re, subprocess, sys

report, folder = sys.argv[1:]
subprocess.run(
    ["xcrun", "xcresulttool", "export", "attachments", "--path", report, "--output-path", folder],
    check=True, stdout=subprocess.DEVNULL)
for test in json.load(open(f"{folder}/manifest.json")):
    prefix = re.sub(r"^.*/test|\(\)$", "", test["testIdentifier"])
    for attachment in test["attachments"]:
        exported = attachment["exportedFileName"]
        name = re.sub(r"_\d+_[0-9A-F-]{36}", "", attachment["suggestedHumanReadableName"])
        stem, extension = os.path.splitext(name)
        extension = extension if extension in (".png", ".txt", ".mp4") else os.path.splitext(exported)[1]
        if extension not in (".png", ".txt", ".mp4") or name.startswith("Debug description"):
            os.remove(f"{folder}/{exported}")
            continue
        stem = re.sub(r"[^A-Za-z0-9 -]+", " ", stem).strip()
        os.rename(f"{folder}/{exported}", f"{folder}/{prefix} - {stem}{extension}")
print("\n".join(sorted(os.listdir(folder))))
