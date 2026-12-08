import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from bootstrap import bootstrap


PROJECT_ROOT = Path(__file__).resolve().parents[1]


class AbyssConfigurationTests(unittest.TestCase):
    def test_css_configuration_is_idempotent_and_preserves_custom_css(self):
        css = "body { color: red; }\n"

        installed = bootstrap.abyss_css(css)

        self.assertIn("@v1.2.3/abyss.css", installed)
        self.assertIn("body { color: red; }", installed)
        self.assertEqual(bootstrap.abyss_css(installed), installed)

    def test_display_preferences_preserve_other_user_preferences(self):
        current = {"CustomPrefs": {"language": "en", "appTheme": "light"}}

        updated = bootstrap.abyss_display_preferences(current)

        self.assertEqual(updated["CustomPrefs"]["language"], "en")
        self.assertEqual(updated["CustomPrefs"]["appTheme"], "dark")
        self.assertEqual(updated["CustomPrefs"]["dashboardTheme"], "dark")
        self.assertEqual(updated["CustomPrefs"]["homesection0"], "resume")
        self.assertEqual(updated["CustomPrefs"]["homesection3"], "latestmedia")
        self.assertEqual(updated["CustomPrefs"]["homesection9"], "none")

    @patch.object(bootstrap, "MEDIA_SERVER", "jellyfin")
    @patch.object(bootstrap, "JELLYFIN_ADMIN_USERNAME", "admin")
    @patch.object(bootstrap, "JELLYFIN_ADMIN_PASSWORD", "test-password")
    def test_configures_server_css_and_the_configured_user(self):
        authentication = {"AccessToken": "token", "User": {"Id": "user-id", "Name": "Admin"}}
        branding = {"CustomCss": "body { color: red; }"}
        display_preferences = {"CustomPrefs": {"language": "en"}}
        with (
            patch.object(bootstrap, "wait_http") as wait_http,
            patch.object(
                bootstrap,
                "request_json",
                side_effect=[authentication, branding, {}, display_preferences, {}],
            ) as request_json,
        ):
            bootstrap.configure_jellyfin()

        wait_http.assert_called_once_with("http://jellyfin:8096/System/Info/Public", "Jellyfin")
        calls = request_json.call_args_list
        self.assertEqual(calls[0].args[0:2], ("POST", "http://jellyfin:8096/Users/AuthenticateByName"))
        self.assertEqual(calls[0].args[2], {"Username": "admin", "Pw": "test-password"})
        self.assertIn("@v1.2.3/abyss.css", calls[2].args[2]["CustomCss"])
        self.assertEqual(calls[4].args[2]["CustomPrefs"]["appTheme"], "dark")
        self.assertEqual(calls[4].args[2]["CustomPrefs"]["language"], "en")

    @patch.object(bootstrap, "MEDIA_SERVER", "plex")
    @patch.object(bootstrap, "request_json")
    def test_does_not_configure_jellyfin_when_plex_is_selected(self, request_json):
        bootstrap.configure_jellyfin()
        request_json.assert_not_called()

    @patch.object(bootstrap, "MEDIA_SERVER", "jellyfin")
    @patch.object(bootstrap, "JELLYFIN_ADMIN_USERNAME", "")
    @patch.object(bootstrap, "JELLYFIN_ADMIN_PASSWORD", "")
    @patch.object(bootstrap, "request_json")
    def test_missing_credentials_skip_api_configuration(self, request_json):
        bootstrap.configure_jellyfin()
        request_json.assert_not_called()

    def test_spotlight_init_script_is_repeatable(self):
        script = PROJECT_ROOT / "bootstrap/jellyfin/custom-cont-init.d/abyss-spotlight.sh"
        with tempfile.TemporaryDirectory() as temporary_directory:
            root = Path(temporary_directory)
            web_dir = root / "web"
            cache_dir = root / "cache" / "v1.2.3"
            (web_dir / "ui").mkdir(parents=True)
            cache_dir.mkdir(parents=True)
            (web_dir / "index.html").write_text("<html><body></body></html>", encoding="utf-8")
            for filename in ("spotlight.html", "spotlight.css", "spotlight-loader.js"):
                (cache_dir / filename).write_text(f"asset: {filename}", encoding="utf-8")
            environment = {
                **os.environ,
                "ABYSS_VERSION": "v1.2.3",
                "ABYSS_WEB_DIR": str(web_dir),
                "ABYSS_CACHE_DIR": str(root / "cache"),
            }

            for _ in range(2):
                subprocess.run([str(script)], env=environment, check=True, capture_output=True, text=True)

            html = (web_dir / "index.html").read_text(encoding="utf-8")
            self.assertEqual(html.count('data-abyss-spotlight></script>'), 1)
            self.assertTrue((web_dir / "ui/spotlight-loader.js").exists())


if __name__ == "__main__":
    unittest.main()
