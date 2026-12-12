#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
INSTALLER="${ROOT}/install-into.sh"

TMPDIR_BASE="$(mktemp -d -t 02os-boot-anim-test-XXXXXX)"
cleanup() {
  rm -rf "${TMPDIR_BASE}"
}
trap cleanup EXIT

# 1. Failed --activate on non-chrootable target must leave sentinel plymouthd.conf untouched and copy zero files.
target_fail="${TMPDIR_BASE}/target-fail"
mkdir -p "${target_fail}/etc/plymouth" "${target_fail}/usr/bin"
printf '[Daemon]\nTheme=custom-sentinel\n' > "${target_fail}/etc/plymouth/plymouthd.conf"
before_sha="$(sha256sum "${target_fail}/etc/plymouth/plymouthd.conf" | awk '{print $1}')"

if "${INSTALLER}" --activate "${target_fail}" >/dev/null 2>&1; then
  echo "FAIL: --activate unexpectedly succeeded on non-chrootable target" >&2
  exit 1
fi

after_sha="$(sha256sum "${target_fail}/etc/plymouth/plymouthd.conf" | awk '{print $1}')"
if [[ "${before_sha}" != "${after_sha}" ]]; then
  echo "FAIL: plymouthd.conf was modified before activation preflight failed" >&2
  exit 1
fi
if [[ -e "${target_fail}/usr/share/plymouth/themes/02-zero-portal" ]]; then
  echo "FAIL: theme assets were copied despite failed activation preflight" >&2
  exit 1
fi

# 2. Failed --activate when arch-chroot is present but target lacks plymouth/mkinitcpio/dconf must not mutate target.
target_missing_cmd="${TMPDIR_BASE}/target-missing-cmd"
fake_bin_missing="${TMPDIR_BASE}/fake-bin-missing"
mkdir -p "${target_missing_cmd}/etc/plymouth" "${target_missing_cmd}/usr/bin" "${fake_bin_missing}"
printf '#!/bin/sh\nexit 0\n' > "${target_missing_cmd}/usr/bin/sh"
chmod +x "${target_missing_cmd}/usr/bin/sh"
printf '[Daemon]\nTheme=keep-me\n' > "${target_missing_cmd}/etc/plymouth/plymouthd.conf"
before_sha2="$(sha256sum "${target_missing_cmd}/etc/plymouth/plymouthd.conf" | awk '{print $1}')"

printf '#!/bin/sh\nexit 0\n' > "${fake_bin_missing}/arch-chroot"
printf '#!/bin/sh\nexit 0\n' > "${fake_bin_missing}/systemd-tmpfiles"
chmod +x "${fake_bin_missing}/arch-chroot" "${fake_bin_missing}/systemd-tmpfiles"

if PATH="${fake_bin_missing}:${PATH}" "${INSTALLER}" --activate "${target_missing_cmd}" >/dev/null 2>&1; then
  echo "FAIL: --activate succeeded despite missing target commands" >&2
  exit 1
fi

after_sha2="$(sha256sum "${target_missing_cmd}/etc/plymouth/plymouthd.conf" | awk '{print $1}')"
if [[ "${before_sha2}" != "${after_sha2}" ]]; then
  echo "FAIL: plymouthd.conf changed when target commands were missing" >&2
  exit 1
fi
if [[ -e "${target_missing_cmd}/usr/share/plymouth/themes/02-zero-portal" ]]; then
  echo "FAIL: theme assets copied when target commands were missing" >&2
  exit 1
fi

# 3. Failed --activate when chroot execution itself fails must not mutate target.
target_bad_chroot="${TMPDIR_BASE}/target-bad-chroot"
fake_bin_bad_chroot="${TMPDIR_BASE}/fake-bin-bad-chroot"
mkdir -p "${target_bad_chroot}/etc/plymouth" "${target_bad_chroot}/usr/bin" "${fake_bin_bad_chroot}"
for cmd in sh plymouth-set-default-theme mkinitcpio dconf; do
  printf '#!/bin/sh\nexit 0\n' > "${target_bad_chroot}/usr/bin/${cmd}"
  chmod +x "${target_bad_chroot}/usr/bin/${cmd}"
done
printf '[Daemon]\nTheme=keep-me-too\n' > "${target_bad_chroot}/etc/plymouth/plymouthd.conf"
before_sha3="$(sha256sum "${target_bad_chroot}/etc/plymouth/plymouthd.conf" | awk '{print $1}')"

printf '#!/bin/sh\nexit 1\n' > "${fake_bin_bad_chroot}/arch-chroot"
printf '#!/bin/sh\nexit 0\n' > "${fake_bin_bad_chroot}/systemd-tmpfiles"
chmod +x "${fake_bin_bad_chroot}/arch-chroot" "${fake_bin_bad_chroot}/systemd-tmpfiles"

if PATH="${fake_bin_bad_chroot}:${PATH}" "${INSTALLER}" --activate "${target_bad_chroot}" >/dev/null 2>&1; then
  echo "FAIL: --activate succeeded despite non-runnable chroot" >&2
  exit 1
fi

after_sha3="$(sha256sum "${target_bad_chroot}/etc/plymouth/plymouthd.conf" | awk '{print $1}')"
if [[ "${before_sha3}" != "${after_sha3}" ]]; then
  echo "FAIL: plymouthd.conf changed when chroot preflight failed" >&2
  exit 1
fi
if [[ -e "${target_bad_chroot}/usr/share/plymouth/themes/02-zero-portal" ]]; then
  echo "FAIL: theme assets copied when chroot preflight failed" >&2
  exit 1
fi

# 4. Successful --activate with runnable mocked chroot installs and runs activation commands.
target_ok_act="${TMPDIR_BASE}/target-ok-act"
fake_bin_ok="${TMPDIR_BASE}/fake-bin-ok"
log_file="${TMPDIR_BASE}/activate.log"
mkdir -p "${target_ok_act}/etc/plymouth" "${target_ok_act}/usr/bin" "${fake_bin_ok}"
for cmd in sh plymouth-set-default-theme mkinitcpio dconf; do
  printf '#!/bin/sh\nexit 0\n' > "${target_ok_act}/usr/bin/${cmd}"
  chmod +x "${target_ok_act}/usr/bin/${cmd}"
done
cat > "${fake_bin_ok}/arch-chroot" <<EOF
#!/bin/sh
echo "arch-chroot \$*" >> "${log_file}"
exit 0
EOF
cat > "${fake_bin_ok}/systemd-tmpfiles" <<EOF
#!/bin/sh
echo "systemd-tmpfiles \$*" >> "${log_file}"
exit 0
EOF
chmod +x "${fake_bin_ok}/arch-chroot" "${fake_bin_ok}/systemd-tmpfiles"

PATH="${fake_bin_ok}:${PATH}" "${INSTALLER}" --activate "${target_ok_act}" >/dev/null
test -f "${target_ok_act}/usr/share/plymouth/themes/02-zero-portal/02-zero-portal.plymouth"
grep -q "plymouth-set-default-theme 02-zero-portal" "${log_file}"
grep -q "mkinitcpio -P" "${log_file}"
grep -q "systemd-tmpfiles --root=${target_ok_act} --create /usr/lib/tmpfiles.d/02os-zero-portal.conf" "${log_file}"
grep -q "dconf update" "${log_file}"

# 5. Copy-only mode succeeds and stages expected assets without requiring activation tools.
target_copy="${TMPDIR_BASE}/target-copy"
mkdir -p "${target_copy}/etc" "${target_copy}/usr"
printf 'keep-mode\n' > "${target_copy}/etc/unrelated.conf"
chmod 640 "${target_copy}/etc/unrelated.conf"
"${INSTALLER}" "${target_copy}" >/dev/null
test -f "${target_copy}/etc/plymouth/plymouthd.conf"
test -f "${target_copy}/usr/share/plymouth/themes/02-zero-portal/02-zero-portal.plymouth"
test -f "${target_copy}/usr/share/gnome-shell/extensions/02-zero-portal@02os/extension.js"

# 6. Ownership and permission hygiene: never preserve source ownership via raw cp -a, enforce safe modes,
#    and leave unrelated system files untouched.
if grep -En '(^|[[:space:];|&])cp[[:space:]]+-[a-zA-Z]*a' "${INSTALLER}" | grep -vq -- '--no-preserve=ownership'; then
  echo "FAIL: install-into.sh invokes cp -a without --no-preserve=ownership" >&2
  exit 1
fi
test "$(stat -c '%a' "${target_copy}/etc/unrelated.conf")" = "640"
test "$(stat -c '%a' "${target_copy}/etc/plymouth/plymouthd.conf")" = "644"
test "$(stat -c '%a' "${target_copy}/usr/lib/tmpfiles.d/02os-zero-portal.conf")" = "644"
test "$(stat -c '%a' "${target_copy}/usr/share/plymouth/themes/02-zero-portal/02-zero-portal.plymouth")" = "644"
test "$(stat -c '%a' "${target_copy}/usr/share/gnome-shell/extensions/02-zero-portal@02os/extension.js")" = "644"
test "$(stat -c '%a' "${target_copy}/usr/share/gnome-shell/extensions/02-zero-portal@02os")" = "755"

echo "boot-animation install-into.sh tests ok"
