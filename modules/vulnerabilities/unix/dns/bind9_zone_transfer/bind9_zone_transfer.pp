# Nothing to apply here: the misconfiguration (allow-transfer { any; } and the leaked
# records) is set on the bind9 service module through <requires_with_params> in
# secgen_metadata.xml, and bind9's own Puppet writes it.
