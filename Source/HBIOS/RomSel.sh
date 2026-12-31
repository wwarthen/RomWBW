#!/bin/sh

# fail on any error
set -e

echo "=== ROM Identifier Selection ==="

# printf "ROMFILE: %s\n" ${ROMFILE}
# printf "ROM_PLATFORM: %s\n" ${ROM_PLATFORM}
# printf "ROM_CONFIG: %s\n" ${ROM_CONFIG}

# User responses are read directly from /dev/tty because stdin may not
# be available to a shell script invoked by make.  Check for terminal
# is only done if a user response is really needed to avoid script
# failures when run standalone.

# It looks like you need to actually open /dev/tty to ensure it really
# exists.  The device node may exist even when there is no controlling
# terminal.  This routine is used as needed for the test.
# Credit to Willy De la Court for his input on this (see Issue #746).

need_tty() {
	if ! (: </dev/tty) 2>/dev/null; then
		echo "ERROR: $1 is missing or invalid, and there is no terminal to prompt for it."
		exit 1
	fi
}

# Prompt for platform, if necessary

platforms=$(find Config -name \*.asm -print | \
	sed -e 's,Config/,,' -e 's/_.*$//' | sort -u | tr '\n' ' ')

while ! echo ${platforms} | grep -q -w -s "${ROM_PLATFORM}" ; do
	need_tty "ROM_PLATFORM (\"${ROM_PLATFORM}\")"
	printf "Enter platform [%s]: " "$platforms"
	read -r ROM_PLATFORM </dev/tty
	ROM_PLATFORM=$(echo "${ROM_PLATFORM}" | tr '[:lower:]' '[:upper:]')
done

# Prompt for configuration, if necessary

configs=$(find Config -name ${ROM_PLATFORM}_\*.asm -print | \
	sed -e 's,Config/,,' -e "s/${ROM_PLATFORM}_//" -e 's/.asm$//' | sort | tr '\n' ' ')

while ! echo ${configs} | grep -q -w -s "${ROM_CONFIG}" ; do
	need_tty "ROM_CONFIG (\"${ROM_CONFIG}\")"
	printf "Enter config for $ROM_PLATFORM [%s]: " "$configs"
	read -r ROM_CONFIG </dev/tty
done

echo "ROM := ${ROM_PLATFORM}_${ROM_CONFIG}" >${ROMFILE}

exit 0
