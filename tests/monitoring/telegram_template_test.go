package monitoring

import (
	"bytes"
	"encoding/xml"
	"io"
	"regexp"
	"strings"
	"testing"
	"text/template"
	"unicode/utf8"
)

type alert struct {
	Labels, Annotations map[string]string
	Values              map[string]float64
	GeneratorURL        string
	Resolved            bool
}

type alerts []alert

func (as alerts) Firing() alerts   { return as.byState(false) }
func (as alerts) Resolved() alerts { return as.byState(true) }
func (as alerts) byState(resolved bool) (out alerts) {
	for _, a := range as {
		if a.Resolved == resolved {
			out = append(out, a)
		}
	}
	return out
}

func render(t *testing.T, as alerts) string {
	t.Helper()
	funcs := template.FuncMap{
		"match": regexp.MatchString,
		"reReplaceAll": func(pattern, replacement, text string) string {
			return regexp.MustCompile(pattern).ReplaceAllString(text, replacement)
		},
	}
	tmpl, err := template.New("test").Option("missingkey=zero").Funcs(funcs).ParseFiles("../../hosts/myosotis/services/monitoring/telegram-alerts.tmpl")
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if err := tmpl.ExecuteTemplate(&out, "infra.telegram.message", struct {
		Alerts      alerts
		ExternalURL string
	}{as, "https://grafana.example/"}); err != nil {
		t.Fatal(err)
	}
	if !utf8.Valid(out.Bytes()) || out.Len() > 4096 {
		t.Fatalf("invalid UTF-8 or oversized message: %d bytes", out.Len())
	}
	dec := xml.NewDecoder(strings.NewReader("<root>" + out.String() + "</root>"))
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
		if e, ok := tok.(xml.StartElement); ok && e.Name.Local != "root" && e.Name.Local != "b" && e.Name.Local != "a" {
			t.Fatalf("unsupported tag: %s", e.Name.Local)
		}
	}
	return out.String()
}

func contains(t *testing.T, out string, fragments ...string) {
	t.Helper()
	for _, fragment := range fragments {
		if !strings.Contains(out, fragment) {
			t.Errorf("missing %q in:\n%s", fragment, out)
		}
	}
}

func TestActiveAndResolvedGroup(t *testing.T) {
	anemone := alert{
		Labels:       map[string]string{"guest": "anemone", "host": "daisy", "service": "pi-telegram-channel.service", "severity": "critical", "job": "node"},
		Annotations:  map[string]string{"summary": "Canal Telegram indisponible", "description": "Inactif depuis dix minutes."},
		Values:       map[string]float64{"A": 1, "B": 1, "C": 1},
		GeneratorURL: "https://grafana.example/alerting/grafana/anemone/view?orgId=1&test=1",
	}
	disk := alert{
		Labels:      map[string]string{"alertname": "Disk usage > 80%", "host": "magnolia", "mountpoint": "/", "severity": "critical"},
		Annotations: map[string]string{"summary": "Disque > 80% sur magnolia", "description": "Usage actuel : 80.80862891269676%"},
		Values:      map[string]float64{"B": 80.80862891269676, "C": 1}, Resolved: true,
	}
	out := render(t, alerts{disk, anemone})
	contains(t, out, "🔴 <b>EN COURS (1)</b>", "CRITIQUE", "Canal Telegram indisponible", "Machine : anemone · Hyperviseur : daisy", "Service : pi-telegram-channel.service", "Inactif depuis dix minutes.", "orgId=1&amp;test=1", "🟢 <b>RÉSOLUES (1)</b>", "Disque &gt; 80% sur magnolia", "Espace utilisé : 80,8 %", "Montage : /")
	for _, noise := range []string{"A=1", "80.80862891269676", "job", "<no value>"} {
		if strings.Contains(out, noise) {
			t.Errorf("unexpected noise %q", noise)
		}
	}
	out = render(t, alerts{disk})
	if !strings.HasPrefix(out, "🟢") {
		t.Errorf("resolution-only message should start with resolved state: %q", out)
	}
	disk.Values = map[string]float64{"B": 0}
	contains(t, render(t, alerts{disk}), "Espace utilisé : 0,0 %")
	disk.Values = nil
	contains(t, render(t, alerts{disk}), "Usage actuel : 80.80862891269676%")
}

func TestMissingFieldsAndEscaping(t *testing.T) {
	out := render(t, alerts{{}, {Labels: map[string]string{"alertname": `Alerte <x> & "café"`}, GeneratorURL: "javascript:bad"}})
	contains(t, out, "Alerte sans résumé", "Alerte &lt;x&gt; &amp; &#34;café&#34;")
	for _, absent := range []string{"Machine :", "Service :", "<no value>", "javascript:"} {
		if strings.Contains(out, absent) {
			t.Errorf("unexpected %q in %q", absent, out)
		}
	}
	contains(t, render(t, nil), "Aucune alerte")
}

func TestLargeGroupKeepsBothStatesAndFitsTelegram(t *testing.T) {
	wide := strings.Repeat(`🪻'&<>",`, 200)
	a := alert{
		Labels:       map[string]string{"guest": wide, "severity": "critical"},
		Annotations:  map[string]string{"summary": wide, "description": wide + "suite"},
		GeneratorURL: "https://grafana.example/" + strings.Repeat("a", 225),
	}
	b := a
	b.Resolved = true
	out := render(t, alerts{a, a, a, a, a, b})
	contains(t, out, "EN COURS (5)", "RÉSOLUES (1)", "Autres alertes non détaillées", "…")
	if count := strings.Count(out, "<b>CRITIQUE"); count != 4 {
		t.Errorf("want 4 detailed alerts, got %d", count)
	}
	if !strings.Contains(strings.SplitN(out, "RÉSOLUES (1)", 2)[1], "<b>CRITIQUE") {
		t.Error("mixed group omitted all resolved details")
	}
}
