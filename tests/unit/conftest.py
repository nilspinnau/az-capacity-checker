"""Pre-patch problematic imports so tests work even when ``cryptography``
(required by ``azure-identity``) cannot be installed (e.g. win-arm64).

This conftest runs *before* any test module is collected, ensuring
``import function_app`` succeeds regardless of the host platform.
"""

import importlib
import importlib.abc
import importlib.machinery
import sys
import types
from unittest.mock import MagicMock

try:
    import cryptography  # noqa: F401
except ImportError:

    class _CryptoLoader(importlib.abc.Loader):
        def create_module(self, spec):
            mod = types.ModuleType(spec.name)
            mod.__path__ = []           # make it a package so sub-imports work
            mod.__loader__ = self
            mod.__spec__ = spec
            # Any attribute access returns a MagicMock
            mod.__getattr__ = lambda name: MagicMock()
            return mod

        def exec_module(self, module):
            pass  # nothing to execute

    class _CryptoFinder(importlib.abc.MetaPathFinder):
        _loader = _CryptoLoader()

        def find_spec(self, fullname, path, target=None):
            if fullname == "cryptography" or fullname.startswith("cryptography."):
                return importlib.machinery.ModuleSpec(
                    fullname,
                    self._loader,
                    is_package=True,
                )
            return None

    sys.meta_path.insert(0, _CryptoFinder())



