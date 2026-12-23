#!/usr/bin/env python3
"""Grant or revoke access to the Ubi Health Researcher Portal.

This script must only be run by a trusted project administrator. It merges the
requested role into the user's existing Firebase custom claims rather than
overwriting unrelated claims.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import firebase_admin
from firebase_admin import auth, credentials


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--service-account", required=True, type=Path)
    identity = parser.add_mutually_exclusive_group(required=True)
    identity.add_argument("--uid")
    identity.add_argument("--email")
    parser.add_argument(
        "--role",
        choices=("researcher", "admin"),
        default="researcher",
    )
    parser.add_argument(
        "--revoke",
        action="store_true",
        help="Remove the selected role instead of granting it.",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    firebase_admin.initialize_app(
        credentials.Certificate(str(args.service_account.expanduser()))
    )
    user = auth.get_user(args.uid) if args.uid else auth.get_user_by_email(args.email)
    claims = dict(user.custom_claims or {})
    if args.revoke:
        claims.pop(args.role, None)
    else:
        claims[args.role] = True
    auth.set_custom_user_claims(user.uid, claims or None)
    action = "Revoked" if args.revoke else "Granted"
    print(f"{action} {args.role} access for {user.email or user.uid} ({user.uid}).")
    print("The user must sign out and sign in again to refresh the ID token.")


if __name__ == "__main__":
    main()
