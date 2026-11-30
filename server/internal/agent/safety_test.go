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
	}

	for _, tc := range tests {
		got := ClassifyCommand(tc.cmd)
		if got.Level != tc.want {
			t.Errorf("ClassifyCommand(%q) = %s (%s), want %s", tc.cmd, got.Level, got.Reason, tc.want)
		}
	}
}
