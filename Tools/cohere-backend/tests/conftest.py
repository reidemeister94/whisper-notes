import os
import sys

# The tests import the backend from the app's resource folder, which SwiftPM copies whole
# into the app bundle: no __pycache__ may appear there, also from test subprocesses.
sys.dont_write_bytecode = True
os.environ["PYTHONDONTWRITEBYTECODE"] = "1"
