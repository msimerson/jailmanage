# https://bats-core.readthedocs.io/en/stable/writing-tests.html

#setup() {
#  load ../jailmanage.sh
#}

@test "test arg exits 0" {
  run ./jailmanage.sh test
  [ "$status" -eq 0 ]
}

@test "test arg prints version banner" {
  run ./jailmanage.sh test
  [[ "${lines[0]}" == v:* ]]
}

@test "no arg prompts for usage" {
  run ./jailmanage.sh
  [ "$status" -eq 1 ]
  [ "${lines[1]}" = "   usage: ./jailmanage.sh [ jailname ]" ]
  [ "$BATS_RUN_COMMAND" = "./jailmanage.sh" ]
}

@test "usage lists each target" {
  run ./jailmanage.sh
  for _t in all audit audit:fix vulnerable versions update clean send mergemaster selfupgrade; do
    [[ "$output" == *"$_t"* ]]
  done
}

@test "fix_jailname leaves a plain name unchanged" {
  source ./jailmanage.sh test
  run fix_jailname webmail
  [ "$status" -eq 0 ]
  [ "$output" = "webmail" ]
}

@test "fix_jailname rewrites - and . to _" {
  source ./jailmanage.sh test
  run fix_jailname web-mail.1
  [ "$status" -eq 0 ]
  [ "$output" = "web_mail_1" ]
}

@test "jail_root_path works" {
  source ./jailmanage.sh test
  run jail_root_path test
  [ "$status" -eq 0 ]
  [ "$output" = "/jails/test" ]
}

@test "jail_root_path honors ZFS_JAIL_MNT" {
  export ZFS_JAIL_MNT=/srv/jails
  source ./jailmanage.sh test
  run jail_root_path test
  [ "$status" -eq 0 ]
  [ "$output" = "/srv/jails/test" ]
}

@test "jail_audit_one reports a clean jail" {
  source ./jailmanage.sh test
  run jail_audit_one webmail true
  [ "$status" -eq 0 ]
  [[ "$output" == *webmail* ]]
}

@test "jail_audit_one reports a vulnerable jail" {
  source ./jailmanage.sh test
  run jail_audit_one webmail "printf 'libfoo-1.0 is vulnerable:\n'; false"
  [ "$status" -eq 1 ]
  [[ "$output" == *libfoo-1.0* ]]
  [[ "$output" != *"is vulnerable"* ]]
}

# pkg audit reports web's packages as vulnerable until pkg upgrade runs there
_fake_pkg() {
  case "$*" in
    *" audit "*)
      if [[ "$*" == *" web audit "* ]] && [ ! -e "$BATS_TEST_TMPDIR/upgraded" ]; then
        printf 'libfoo-1.0 is vulnerable:\npy311-bar-2.3_1 is vulnerable:\n'
        return 1
      fi
      ;;
    *" upgrade "*)
      echo "$@"
      [ -n "$FAKE_PKG_NO_FIX" ] || touch "$BATS_TEST_TMPDIR/upgraded"
      ;;
  esac
}

@test "jail_audit_fix upgrades each vulnerable package in each jail" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS="dns web"; }
  SUDO=_fake_pkg
  run jail_audit_fix
  [ "$status" -eq 0 ]
  [[ "$output" == *"pkg -o PKG_RWHICH_DATABASE=NO -j web upgrade -y libfoo"* ]]
  [[ "$output" == *"pkg -o PKG_RWHICH_DATABASE=NO -j web upgrade -y py311-bar"* ]]
  [[ "$output" != *"-j dns"* ]]
}

@test "jail_audit_fix only fixes the named jail" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS="dns web"; }
  SUDO=_fake_pkg
  run jail_audit_fix dns
  [ "$status" -eq 0 ]
  [[ "$output" != *"upgrade"* ]]
}

@test "jail_audit_fix fails when packages are still vulnerable after upgrade" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS="web"; }
  SUDO=_fake_pkg
  FAKE_PKG_NO_FIX=1
  run jail_audit_fix
  [ "$status" -eq 1 ]
  [[ "$output" == *"web still vulnerable"* ]]
  [[ "$output" == *"libfoo"* ]]
  [[ "$output" == *"not fixed: web"* ]]
}

@test "jail_audit_fix fails when pkg audit fails" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS="web"; }
  _audit_fails() { [ "$4" = audit ] && return 1; echo "$@"; }
  SUDO=_audit_fails
  run jail_audit_fix
  [ "$status" -eq 1 ]
  [[ "$output" == *"web: pkg audit failed"* ]]
  [[ "$output" != *"upgrade"* ]]
}

@test "jail_exec_all runs the command in each running jail" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS="dns web"; }
  SUDO=echo
  run jail_exec_all pkg install -y pkg
  [ "$status" -eq 0 ]
  [[ "$output" == *"/usr/sbin/jexec -l dns pkg install -y pkg"* ]]
  [[ "$output" == *"/usr/sbin/jexec -l web pkg install -y pkg"* ]]
}

@test "jail_exec_all reports only the jails where the command failed" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS="dns web mail"; }
  _fail_in_web() { [ "$3" != web ]; }
  SUDO=_fail_in_web
  run jail_exec_all true
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed in: web"* ]]
}

@test "jail_exec_all fails when no jails are running" {
  source ./jailmanage.sh test
  _get_running_jails() { RUNNING_JAILS=""; }
  run jail_exec_all true
  [ "$status" -eq 1 ]
  [[ "$output" == *"no running jails"* ]]
}

@test "jail_userland_version reads a stopped jail's version without running it" {
  source ./jailmanage.sh test
  jail_is_running() { return 1; }
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\ntouch "%s/ran"\nUSERLAND_VERSION="14.1-RELEASE-p5"\n' "$BATS_TEST_TMPDIR" \
    > "$BATS_TEST_TMPDIR/bin/freebsd-version"
  chmod 755 "$BATS_TEST_TMPDIR/bin/freebsd-version"
  run jail_userland_version stopped "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "$output" = "14.1-RELEASE-p5" ]
  [ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "jail_conf_block matches the jail name literally" {
  source ./jailmanage.sh test
  printf 'webX1 {\n  path = "/wrong";\n}\nweb.1 {\n  path = "/right";\n}\n' \
    > "$BATS_TEST_TMPDIR/jail.conf"
  run jail_conf_block web.1 "$BATS_TEST_TMPDIR/jail.conf"
  [ "$status" -eq 0 ]
  [[ "$output" == *"/right"* ]]
  [[ "$output" != *"/wrong"* ]]
}

@test "jail_conf_block does not match a jail name prefix" {
  source ./jailmanage.sh test
  printf 'webmail {\n  path = "/wrong";\n}\nweb{\n  path = "/right";\n}\n' \
    > "$BATS_TEST_TMPDIR/jail.conf"
  run jail_conf_block web "$BATS_TEST_TMPDIR/jail.conf"
  [ "$status" -eq 0 ]
  [[ "$output" == *"/right"* ]]
  [[ "$output" != *"/wrong"* ]]
}

@test "jail_conf_block finds a block whose brace is on the next line" {
  source ./jailmanage.sh test
  printf 'webmail\n{\n  path = "/wrong";\n}\nweb\n\n{\n  path = "/right";\n}\n' \
    > "$BATS_TEST_TMPDIR/jail.conf"
  run jail_conf_block web "$BATS_TEST_TMPDIR/jail.conf"
  [ "$status" -eq 0 ]
  [[ "$output" == *"/right"* ]]
  [[ "$output" != *"/wrong"* ]]
}

@test "jail_conf_block ignores a bare name not followed by a brace" {
  source ./jailmanage.sh test
  printf 'web\nother {\n  path = "/wrong";\n}\n' > "$BATS_TEST_TMPDIR/jail.conf"
  run jail_conf_block web "$BATS_TEST_TMPDIR/jail.conf"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "jail_update_one refuses a jail version that injects options" {
  source ./jailmanage.sh test
  jail_root_path() { echo "$BATS_TEST_TMPDIR"; }
  jail_userland_version() { echo "14.1-RELEASE-p5 -b /"; }
  SUDO=echo
  run jail_update_one evil
  [[ "$output" == *"skipping evil"* ]]
  [[ "$output" != *"freebsd-update -b"* ]]
}

@test "jail_conf_names lists jails in each declaration layout" {
  source ./jailmanage.sh test
  cat > "$BATS_TEST_TMPDIR/jail.conf" <<'CONF'
# comment {
exec.start = "/bin/sh /etc/rc";
path = "/jails/${name}";
persist;

dns {
  path = "/jails/dns";
}
web.1{
  path = "/jails/web.1";
}
mail

{
  path = "/jails/mail";
}
#old {
#}
CONF
  run jail_conf_names "$BATS_TEST_TMPDIR/jail.conf"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'dns\nweb.1\nmail')" ]
}
