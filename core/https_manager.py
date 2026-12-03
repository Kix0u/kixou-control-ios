"""
Kixou Control Center - Local HTTPS Certificate Manager
Creates a tiny private PKI:
  * kixou-ca.crt / kixou-ca.key       -> root CA (install once on the iPhone)
  * kixou-server.crt / kixou-server.key -> TLS leaf signed by the CA

A secure origin is required by iOS Safari for Service Workers, PWA installation
and Web Push. The leaf embeds kixou.local, localhost and the current LAN /
hotspot IPs as SANs, so the dashboard keeps working when the network changes
(a regeneration is flagged automatically).
"""

from __future__ import annotations

import ipaddress
import logging
import os
import socket
import subprocess
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Dict, List, Optional

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import ExtendedKeyUsageOID, NameOID

logger = logging.getLogger("Kixou.HTTPS")

BASE_DIR = Path(__file__).resolve().parent.parent
CERT_DIR = BASE_DIR / "certs"
CA_CERT_FILE = CERT_DIR / "kixou-ca.crt"
CA_KEY_FILE = CERT_DIR / "kixou-ca.key"
CERT_FILE = CERT_DIR / "kixou-server.crt"
KEY_FILE = CERT_DIR / "kixou-server.key"
HTTPS_PORT = 8443

CA_VALIDITY_DAYS = 3650
LEAF_VALIDITY_DAYS = 800


class HTTPSManager:
    def __init__(self) -> None:
        CERT_DIR.mkdir(parents=True, exist_ok=True)

    # ------------------------------------------------------------------- state
    def cert_exists(self) -> bool:
        return all(path.exists() for path in (CA_CERT_FILE, CA_KEY_FILE, CERT_FILE, KEY_FILE))

    def _load_cert(self, path: Path) -> Optional[x509.Certificate]:
        try:
            if path.exists():
                return x509.load_pem_x509_certificate(path.read_bytes())
        except Exception as exc:
            logger.debug(f"cert read {path.name}: {exc}")
        return None

    def _cert_sans(self) -> List[str]:
        cert = self._load_cert(CERT_FILE)
        if cert is None:
            return []
        try:
            san = cert.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
            values: List[str] = []
            for entry in san:
                if isinstance(entry, x509.DNSName):
                    values.append(entry.value)
                elif isinstance(entry, x509.IPAddress):
                    values.append(str(entry.value))
            return values
        except Exception as exc:
            logger.debug(f"cert SAN read: {exc}")
            return []

    def status(self, lan_ip: str = "", hotspot_ip: str = "") -> Dict[str, object]:
        sans = self._cert_sans()
        expires = None
        cert = self._load_cert(CERT_FILE)
        if cert is not None:
            try:
                expires = cert.not_valid_after_utc.isoformat()
            except Exception:
                pass
        missing = [ip for ip in (lan_ip, hotspot_ip) if ip and ip not in sans]
        return {
            "enabled": self.cert_exists(),
            "port": HTTPS_PORT,
            "lan_url": f"https://{lan_ip}:{HTTPS_PORT}" if lan_ip else "",
            "hotspot_url": f"https://{hotspot_ip}:{HTTPS_PORT}" if hotspot_ip else "",
            "mdns_url": f"https://kixou.local:{HTTPS_PORT}",
            "sans": sans,
            "expires": expires,
            "needs_regeneration": bool(missing),
            "missing_ips": missing,
            "ca_download": "/api/https/ca",
        }

    # -------------------------------------------------------------- generation
    def _san_entries(self, lan_ip: str, hotspot_ip: str) -> List[x509.GeneralName]:
        sans_dns = {"kixou.local", "localhost", socket.gethostname().lower()}
        sans_ip = {"127.0.0.1"}
        for candidate in (lan_ip, hotspot_ip):
            if not candidate:
                continue
            try:
                ipaddress.ip_address(candidate)
                sans_ip.add(candidate)
            except ValueError:
                sans_dns.add(candidate)
        entries: List[x509.GeneralName] = [x509.DNSName(name) for name in sorted(sans_dns)]
        entries += [x509.IPAddress(ipaddress.ip_address(ip)) for ip in sorted(sans_ip)]
        return entries

    def _build_ca(self):
        now = datetime.now(timezone.utc)
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        subject = x509.Name(
            [
                x509.NameAttribute(NameOID.COMMON_NAME, "Kixou Local CA"),
                x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Kixou Control Center"),
                x509.NameAttribute(NameOID.ORGANIZATIONAL_UNIT_NAME, "Local Dashboard"),
            ]
        )
        cert = (
            x509.CertificateBuilder()
            .subject_name(subject)
            .issuer_name(subject)
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(days=1))
            .not_valid_after(now + timedelta(days=CA_VALIDITY_DAYS))
            .add_extension(x509.BasicConstraints(ca=True, path_length=0), critical=True)
            .add_extension(
                x509.KeyUsage(
                    digital_signature=True,
                    content_commitment=False,
                    key_encipherment=False,
                    data_encipherment=False,
                    key_agreement=False,
                    key_cert_sign=True,
                    crl_sign=False,
                    encipher_only=False,
                    decipher_only=False,
                ),
                critical=True,
            )
            .sign(key, hashes.SHA256())
        )
        return key, cert

    def _write_key(self, path: Path, key) -> None:
        path.write_bytes(
            key.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )
        try:
            path.chmod(0o600)
        except Exception:
            pass
        # POSIX chmod is a no-op on Windows: lock the private key down with ACLs.
        if os.name == "nt":
            user = os.environ.get("USERNAME")
            if user:
                try:
                    subprocess.run(
                        ["icacls", str(path), "/inheritance:r", "/grant:r", f"{user}:F"],
                        capture_output=True,
                        timeout=10,
                        check=False,
                        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
                    )
                except (OSError, subprocess.SubprocessError):
                    pass

    def generate(self, lan_ip: str = "", hotspot_ip: str = "") -> Dict[str, object]:
        now = datetime.now(timezone.utc)
        ca_key, ca_cert = self._build_ca()

        server_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        server_name = x509.Name(
            [
                x509.NameAttribute(NameOID.COMMON_NAME, "kixou.local"),
                x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Kixou Control Center"),
            ]
        )
        server_cert = (
            x509.CertificateBuilder()
            .subject_name(server_name)
            .issuer_name(ca_cert.subject)
            .public_key(server_key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - timedelta(days=1))
            .not_valid_after(now + timedelta(days=LEAF_VALIDITY_DAYS))
            .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
            .add_extension(
                x509.KeyUsage(
                    digital_signature=True,
                    content_commitment=False,
                    key_encipherment=True,
                    data_encipherment=False,
                    key_agreement=False,
                    key_cert_sign=False,
                    crl_sign=False,
                    encipher_only=False,
                    decipher_only=False,
                ),
                critical=True,
            )
            .add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]), critical=False)
            .add_extension(x509.SubjectAlternativeName(self._san_entries(lan_ip, hotspot_ip)), critical=False)
            .sign(ca_key, hashes.SHA256())
        )

        CA_CERT_FILE.write_bytes(ca_cert.public_bytes(serialization.Encoding.PEM))
        self._write_key(CA_KEY_FILE, ca_key)
        CERT_FILE.write_bytes(server_cert.public_bytes(serialization.Encoding.PEM))
        self._write_key(KEY_FILE, server_key)

        logger.info(
            f"[+] HTTPS PKI generated for {lan_ip or 'LAN'} / {hotspot_ip or 'hotspot'} (leaf {LEAF_VALIDITY_DAYS} d)"
        )
        return self.status(lan_ip, hotspot_ip)

    def ensure_certificate(self, lan_ip: str = "", hotspot_ip: str = "") -> Dict[str, object]:
        status = self.status(lan_ip, hotspot_ip)
        if not status["enabled"] or status["needs_regeneration"]:
            return self.generate(lan_ip, hotspot_ip)
        return status


https_manager = HTTPSManager()
