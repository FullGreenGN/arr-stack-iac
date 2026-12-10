import unittest
from unittest.mock import call, patch

from bootstrap import bootstrap


class AuthentikBootstrapTests(unittest.TestCase):
    @patch.object(bootstrap.time, "sleep")
    @patch.object(bootstrap, "get_uuid")
    def test_waits_until_default_flows_are_available(self, get_uuid, sleep):
        get_uuid.side_effect = [
            RuntimeError("Authentik flow not found: default-provider-authorization-implicit-consent"),
            "authorization-id",
            "invalidation-id",
            "authentication-id",
            "enrollment-id",
        ]

        flows = bootstrap.wait_for_authentik_flows("http://authentik-server:9000", attempts=3)

        self.assertEqual(
            flows,
            {
                "authorization": "authorization-id",
                "invalidation": "invalidation-id",
                "authentication": "authentication-id",
                "enrollment": "enrollment-id",
            },
        )
        self.assertEqual(sleep.call_args_list, [call(2)])

    @patch.object(bootstrap.time, "sleep")
    @patch.object(bootstrap, "get_uuid", side_effect=RuntimeError("API request failed"))
    def test_does_not_retry_unrelated_authentik_errors(self, get_uuid, sleep):
        with self.assertRaisesRegex(RuntimeError, "API request failed"):
            bootstrap.wait_for_authentik_flows("http://authentik-server:9000")

        get_uuid.assert_called_once()
        sleep.assert_not_called()


if __name__ == "__main__":
    unittest.main()
