# The SSH-from-ddhelper rule was first added by hand (CLI) on 2026-12-16 to get
# into the box. Adopt it into state instead of recreating it, which would fail
# with InvalidPermission.Duplicate. Key = "<from>-<to>-<proto>-<index>"; index 10
# = 2 SIP + 5 RTP + 1 admin 8443 + 2 cluster SIP rules before it.
# Safe to delete this file after the apply has run.
import {
  to = module.ec2_migrated.aws_vpc_security_group_ingress_rule.this["22-22-tcp-10"]
  id = "sgr-04bb39292a1a30f6c"
}
