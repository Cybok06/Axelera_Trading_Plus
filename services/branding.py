"""Current public brand and provider settings that need a verified sender ID."""
import os


COMPANY_NAME = "AXELERA TRADING PLUS"

# SMS providers may require a registered sender ID. Keep the existing sender
# until AXELERA_SMS_SENDER_ID is configured for the account.
SMS_SENDER_ID = os.environ.get("AXELERA_SMS_SENDER_ID") or os.environ.get("ARKESEL_SENDER_ID") or "SMARTLIVING"
