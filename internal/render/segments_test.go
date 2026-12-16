package render

import "testing"

func TestNewStyleWithoutColour(t *testing.T) {
	s := NewStyle(false)
	if s != (Style{}) {
		t.Errorf("NewStyle(false) = %#v, want every code empty", s)
	}
	if got := NewStyle(true).Reset; got != "\x1b[0m" {
		t.Errorf("Reset = %q", got)
	}
}

func TestLevel(t *testing.T) {
	s := NewStyle(true)
	cases := map[int]string{0: s.Green, 49: s.Green, 50: s.Yellow, 79: s.Yellow, 80: s.Red, 150: s.Red}
	for p, want := range cases {
		if got := s.Level(p); got != want {
			t.Errorf("Level(%d) = %q, want %q", p, got, want)
		}
	}
}

func TestBar(t *testing.T) {
	cases := []struct {
		pct, width int
		want       string
	}{
		{0, 10, "▱▱▱▱▱▱▱▱▱▱"},
		{42, 10, "▰▰▰▰▱▱▱▱▱▱"},
		{45, 10, "▰▰▰▰▰▱▱▱▱▱"},
		{100, 5, "▰▰▰▰▰"},
		{250, 5, "▰▰▰▰▰"},
		{30, 5, "▰▰▱▱▱"},
	}
	for _, c := range cases {
		if got := Bar(c.pct, c.width); got != c.want {
			t.Errorf("Bar(%d, %d) = %q, want %q", c.pct, c.width, got, c.want)
		}
	}
}

func TestContextSegment(t *testing.T) {
	s := NewStyle(false)
	if got := s.Context(42, true); got != "ctx ▰▰▰▰▱▱▱▱▱▱ 42%" {
		t.Errorf("Context(42) = %q", got)
	}
	if got := s.Context(0, false); got != "ctx ▱▱▱▱▱▱▱▱▱▱ –" {
		t.Errorf("Context(unknown) = %q", got)
	}
	c := NewStyle(true)
	if got := c.Context(85, true); got != "ctx "+c.Red+"▰▰▰▰▰▰▰▰▰▱ 85%"+c.Reset {
		t.Errorf("Context(85) coloured = %q", got)
	}
	if got := c.Context(0, false); got != "ctx "+c.Dim+"▱▱▱▱▱▱▱▱▱▱ –"+c.Reset {
		t.Errorf("Context(85) coloured = %q", got)
	}
}

func TestCostSegment(t *testing.T) {
	c := NewStyle(true)
	cases := []struct {
		cents int64
		want  string
	}{
		{0, c.Green + "$0.00" + c.Reset},
		{1234, c.Yellow + "$12.34" + c.Reset},
		{999, c.Green + "$9.99" + c.Reset},
		{1000, c.Yellow + "$10.00" + c.Reset},
		{5000, c.Red + "$50.00" + c.Reset},
		{6464, c.Red + "$64.64" + c.Reset},
		{5, c.Green + "$0.05" + c.Reset},
	}
	for _, tc := range cases {
		if got := c.Cost(tc.cents, 1000, 5000); got != tc.want {
			t.Errorf("Cost(%d) = %q, want %q", tc.cents, got, tc.want)
		}
	}
}
