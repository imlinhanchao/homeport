package agent

import "testing"

func TestClassifyCommand(t *testing.T) {
	tests := []struct {
		cmd  string
		want RiskLevel
	}{
		{"df -h && free -m", RiskReadOnly},
		{"ps aux | grep nginx | head -n 10", RiskReadOnly},
		{"systemctl status nginx --no-pager", RiskReadOnly},
		{"docker ps -a", RiskReadOnly},
		{"ss -tulnp", RiskReadOnly},
		{"journalctl -u docker -n 50 --no-pager", RiskReadOnly},
		{"cat /etc/nginx/nginx.conf", RiskReadOnly},
		{"systemctl restart nginx", RiskWrite},
		{"apt-get update && apt-get install -y htop", RiskWrite},
		{"echo foo > /tmp/bar", RiskWrite},
		{"find /tmp -name '*.log' -delete", RiskWrite},
		{"sed -i 's/a/b/g' /etc/hosts", RiskWrite},
		{"cat /etc/shadow", RiskWrite},
		{"rm -rf /", RiskBlocked},
		{"rm -rf /*", RiskBlocked},
		{"mkfs.ext4 /dev/sdb1", RiskBlocked},
		{"dd if=/dev/zero of=/dev/sda bs=1M", RiskBlocked},
		{":(){ :|:& };:", RiskBlocked},
		{"reboot", RiskBlocked},

		// macOS commands
		{"sw_vers && vm_stat", RiskReadOnly},
		{"top -l 1 -n 0", RiskReadOnly},
		{"diskutil apfs list", RiskReadOnly},
		{"launchctl list | head -n 20", RiskReadOnly},
		{"du -x -d 1 /System/Volumes/Data 2>/dev/null | sort -hr | head -20", RiskReadOnly},
		{"df -h 2>&1", RiskReadOnly},
		{"tmutil listlocalsnapshots / 2>/dev/null", RiskReadOnly},
		{"tmutil thinlocalsnapshots / 10000000000 4", RiskWrite},
		{"echo foo 2>/dev/null > /tmp/bar", RiskWrite},
		{"ls 2>/tmp/err.log", RiskWrite},
		{"diskutil eraseDisk APFS Untitled disk2", RiskBlocked},

		// Windows OpenSSH / PowerShell commands
		{`powershell -NoProfile -Command "Get-Process | Sort-Object WS -Descending | Select-Object -First 15"`, RiskReadOnly},
		{`powershell -NoProfile -Command "Get-NetTCPConnection -State Listen | Format-Table -AutoSize"`, RiskReadOnly},
		{"sc query wuauserv", RiskReadOnly},
		{`cmd /c "tasklist && ipconfig /all"`, RiskReadOnly},
		{`powershell -Command "Restart-Service Spooler"`, RiskWrite},
		{`powershell -EncodedCommand SQBuAHYAbwBrAGUA`, RiskWrite},
		{`Get-Content C:\Windows\System32\config\SAM`, RiskWrite},
		{"Format-Volume -DriveLetter D -FileSystem NTFS", RiskBlocked},
		{"Restart-Computer -Force", RiskBlocked},
		{`Remove-Item -Recurse -Force C:\`, RiskBlocked},
	}

	for _, tc := range tests {
		got := ClassifyCommand(tc.cmd)
		if got.Level != tc.want {
			t.Errorf("ClassifyCommand(%q) = %s (%s), want %s", tc.cmd, got.Level, got.Reason, tc.want)
		}
	}
}
