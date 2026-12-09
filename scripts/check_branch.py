import os
import subprocess
import sys

protected = {"main", "develop"}
branch = subprocess.check_output(["git", "branch", "--show-current"], text=True).strip()
destination = os.environ.get("PRE_COMMIT_REMOTE_BRANCH", "").removeprefix("refs/heads/")
if branch in protected or destination in protected:
    sys.exit("Open a pull request from a topic branch to update main or develop.")
