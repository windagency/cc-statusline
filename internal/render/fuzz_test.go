package render

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode"

	"github.com/windagency/cc-statusline/internal/payload"
)

// FuzzRender: any payload renders without panicking and, with colour off,
// without a single control character besides the line breaks.
func FuzzRender(f *testing.F) {
	fixtures, _ := filepath.Glob("../../tests/fixtures/*.json")
	for _, name := range fixtures {
		if b, err := os.ReadFile(name); err == nil {
			f.Add(b)
		}
	}
	f.Add([]byte(`{"model":{"display_name":"a\u001b[31mb"},"cost":{"total_cost_usd":"1e308"}}`))
	f.Add([]byte(`{"context_window":{"used_percentage":-1e308,"context_window_size":1e400}}`))

	opts := Options{Style: NewStyle(false), WarnCents: 1000, CritCents: 5000, Now: 1797294811,
		Git: func(string) string { return "" }}
	f.Fuzz(func(t *testing.T, in []byte) {
		v, err := payload.Parse(bytes.NewReader(in))
		if err != nil {
			return
		}
		out := Render(v, opts)
		if strings.ContainsFunc(out, func(r rune) bool { return unicode.IsControl(r) && r != '\n' }) {
			t.Errorf("control character in %q", out)
		}
	})
}
