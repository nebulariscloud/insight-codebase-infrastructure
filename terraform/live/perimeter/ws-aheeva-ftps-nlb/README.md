# ws-aheeva-ftps-nlb

Internet-facing NLB in the Perimeter ingress VPC that fronts **WS Aheeva**
(`10.12.1.66`, Windows / IIS FTP, shared-prod). Clients drop daily files over
**implicit FTPS**: control on `990`, passive data on `40000-40019`.

Sibling of `production/ws-aheeva`, which owns the instance and its SG (it
already allows `990` and `40000-40019` from the ingress VPC `10.0.0.0/20`).

## Shape

- One listener + target group per port (control + 20 passive), all forwarding
  raw TCP to the IP target over the TGW. 21 listeners, under the 50 limit.
- Every target group health-checks `990`: passive ports only listen during a
  transfer.
- SNAT on (`preserve_client_ip = false`), same as the sftp NLBs. IIS sees NLB
  private IPs, never client IPs, so the **client allowlist lives here**, in
  `allowed_source_cidrs`, not on the instance.
- No EIPs (SCP). The per-AZ AWS-managed IPs are stable and exported as
  `nlb_public_ips`.

## After apply: point IIS at the NLB

IIS still advertises the old WS Aheeva public IP (`23.20.175.146`) in its
`PASV` replies. Pick **one** of `nlb_public_ips` and set it on WS Aheeva
(PowerShell as Administrator):

```powershell
& "$env:windir\system32\inetsrv\appcmd.exe" set config -section:system.applicationHost/sites "/[name='ftp'].ftpServer.firewallSupport.externalIp4Address:<NLB_IP>" /commit:apphost
Restart-Service ftpsvc
```

## Client instructions

- Connect to that **same IP** on port `990` (implicit TLS), not the DNS name.
  IIS requires the data connection to come from the same address as the
  control connection. Each NLB node SNATs from its own IP, so both channels
  must hit the same node.
- Allowlist **both** `nlb_public_ips` for outbound traffic.

## Known limits

- NLB TCP idle timeout is 350 s. A control connection idle that long during a
  large transfer can be dropped. Clients with long transfers should enable
  keepalive (NOOP).
- The passive range here, in `production/ws-aheeva`, and in IIS
  (`firewallSupport` 40000-40019) must stay in sync.
