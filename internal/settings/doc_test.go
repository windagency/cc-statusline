package settings

import "testing"

func roundTrip(t *testing.T, in string) string {
	t.Helper()
	d, err := ParseDocument([]byte(in))
	if err != nil {
		t.Fatalf("ParseDocument(%q): %v", in, err)
	}
	return string(d.Marshal())
}

func TestMarshalLikeJq(t *testing.T) {
	in := `{"b":1.50,"a":{"z":[],"y":{},"x":[1,{"k":"v"}]},"n":null,"t":true,"f":false}`
	want := `{
  "b": 1.50,
  "a": {
    "z": [],
    "y": {},
    "x": [
      1,
      {
        "k": "v"
      }
    ]
  },
  "n": null,
  "t": true,
  "f": false
}
`
	if got := roundTrip(t, in); got != want {
		t.Errorf("got:\n%s\nwant:\n%s", got, want)
	}
}

func TestKeepsNumbersAsWritten(t *testing.T) {
	want := "{\n  \"a\": 1e2,\n  \"b\": -0.0,\n  \"c\": 12345678901234567890123\n}\n"
	if got := roundTrip(t, `{"a":1e2,"b":-0.0,"c":12345678901234567890123}`); got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestStringEscapesLikeJq(t *testing.T) {
	in := `{"s":"q\"\\\/\u0001\u007f é<>&\t\n\r\b\f"}`
	want := "{\n  \"s\": \"q\\\"\\\\/\\u0001\\u007f é<>&\\t\\n\\r\\b\\f\"\n}\n"
	if got := roundTrip(t, in); got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestDuplicateKeyTakesTheLastValueInTheFirstPlace(t *testing.T) {
	want := "{\n  \"a\": 3,\n  \"b\": 2\n}\n"
	if got := roundTrip(t, `{"a":1,"b":2,"a":3}`); got != want {
		t.Errorf("got %q, want %q", got, want)
	}
}

func TestParseDocumentNeedsOneObject(t *testing.T) {
	for _, in := range []string{"", "  ", "[]", `"x"`, "null", "{}{}", `{"a":1} x`, "{", `{"a":}`} {
		if _, err := ParseDocument([]byte(in)); err == nil {
			t.Errorf("ParseDocument(%q): want an error", in)
		}
	}
	if got := roundTrip(t, " {} \n"); got != "{}\n" {
		t.Errorf("empty object: got %q", got)
	}
}

func TestGetSetDelete(t *testing.T) {
	d, err := ParseDocument([]byte(`{"theme":"dark","statusLine":{"command":"old"},"z":1}`))
	if err != nil {
		t.Fatal(err)
	}
	if got := d.StatusLineCommand(); got != "old" {
		t.Errorf("StatusLineCommand = %q", got)
	}
	d.SetStatusLine("new")
	want := `{
  "theme": "dark",
  "statusLine": {
    "type": "command",
    "command": "new",
    "padding": 0
  },
  "z": 1
}
`
	if got := string(d.Marshal()); got != want {
		t.Errorf("set in place:\n%s", got)
	}
	d.DeleteStatusLine()
	if got := string(d.Marshal()); got != "{\n  \"theme\": \"dark\",\n  \"z\": 1\n}\n" {
		t.Errorf("deleted:\n%s", got)
	}
	d.SetStatusLine("again")
	if got := string(d.Marshal()); got != "{\n  \"theme\": \"dark\",\n  \"z\": 1,\n  \"statusLine\": {\n    \"type\": \"command\",\n    \"command\": \"again\",\n    \"padding\": 0\n  }\n}\n" {
		t.Errorf("appended:\n%s", got)
	}
}

func TestStatusLineCommandWhenAbsentOrOdd(t *testing.T) {
	for _, in := range []string{`{}`, `{"statusLine":"x"}`, `{"statusLine":{"command":5}}`, `{"statusLine":null}`} {
		d, err := ParseDocument([]byte(in))
		if err != nil {
			t.Fatal(err)
		}
		if got := d.StatusLineCommand(); got != "" {
			t.Errorf("%s: got %q", in, got)
		}
	}
}
