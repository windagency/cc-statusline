// Package settings installs and removes the statusline in Claude Code's
// settings.json. The file is edited without reordering it: keys keep their
// order and numbers their spelling, and it is written with 2-space
// indentation, as jq writes it for install.sh.
package settings

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
)

// Document is a settings.json: one JSON object.
type Document struct{ root *object }

// object keeps its keys in order. A repeated key takes the last value, in
// the first key's place, as jq reads it.
type object struct {
	keys []string
	vals map[string]any
}

func (o *object) set(k string, v any) {
	if _, ok := o.vals[k]; !ok {
		o.keys = append(o.keys, k)
	}
	o.vals[k] = v
}

func (o *object) del(k string) {
	if _, ok := o.vals[k]; !ok {
		return
	}
	delete(o.vals, k)
	for i, key := range o.keys {
		if key == k {
			o.keys = append(o.keys[:i], o.keys[i+1:]...)
			return
		}
	}
}

// ErrNotAnObject is returned for a file that is not exactly one JSON object.
var ErrNotAnObject = errors.New("must hold a single JSON object")

// ParseDocument reads exactly one JSON object.
func ParseDocument(b []byte) (*Document, error) {
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.UseNumber()
	v, err := readValue(dec)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrNotAnObject, err)
	}
	obj, ok := v.(*object)
	if !ok {
		return nil, ErrNotAnObject
	}
	if _, err := dec.Token(); err != io.EOF {
		return nil, ErrNotAnObject
	}
	return &Document{root: obj}, nil
}

func readValue(dec *json.Decoder) (any, error) {
	tok, err := dec.Token()
	if err != nil {
		return nil, err
	}
	switch tok {
	case json.Delim('{'):
		obj := &object{vals: map[string]any{}}
		for dec.More() {
			kt, err := dec.Token()
			if err != nil {
				return nil, err
			}
			v, err := readValue(dec)
			if err != nil {
				return nil, err
			}
			obj.set(kt.(string), v)
		}
		_, err := dec.Token() // }
		return obj, err
	case json.Delim('['):
		arr := []any{}
		for dec.More() {
			v, err := readValue(dec)
			if err != nil {
				return nil, err
			}
			arr = append(arr, v)
		}
		_, err := dec.Token() // ]
		return arr, err
	default:
		return tok, nil // string, json.Number, bool or nil
	}
}

// StatusLineCommand is statusLine.command, or "" when there is none.
func (d *Document) StatusLineCommand() string {
	sl, ok := d.root.vals["statusLine"].(*object)
	if !ok {
		return ""
	}
	cmd, _ := sl.vals["command"].(string)
	return cmd
}

// SetStatusLine sets statusLine to run command, in place when present.
func (d *Document) SetStatusLine(command string) {
	sl := &object{vals: map[string]any{}}
	sl.set("type", "command")
	sl.set("command", command)
	sl.set("padding", json.Number("0"))
	d.root.set("statusLine", sl)
}

// DeleteStatusLine removes statusLine.
func (d *Document) DeleteStatusLine() { d.root.del("statusLine") }

// Marshal writes the document as jq does: 2-space indentation, a newline
// at the end.
func (d *Document) Marshal() []byte {
	var b strings.Builder
	writeValue(&b, d.root, "")
	b.WriteByte('\n')
	return []byte(b.String())
}

func writeValue(b *strings.Builder, v any, indent string) {
	inner := indent + "  "
	switch x := v.(type) {
	case *object:
		if len(x.keys) == 0 {
			b.WriteString("{}")
			return
		}
		b.WriteString("{\n")
		for i, k := range x.keys {
			b.WriteString(inner)
			writeString(b, k)
			b.WriteString(": ")
			writeValue(b, x.vals[k], inner)
			if i < len(x.keys)-1 {
				b.WriteByte(',')
			}
			b.WriteByte('\n')
		}
		b.WriteString(indent + "}")
	case []any:
		if len(x) == 0 {
			b.WriteString("[]")
			return
		}
		b.WriteString("[\n")
		for i, item := range x {
			b.WriteString(inner)
			writeValue(b, item, inner)
			if i < len(x)-1 {
				b.WriteByte(',')
			}
			b.WriteByte('\n')
		}
		b.WriteString(indent + "]")
	case string:
		writeString(b, x)
	case json.Number:
		b.WriteString(string(x))
	case bool:
		fmt.Fprint(b, x)
	case nil:
		b.WriteString("null")
	}
}

// writeString escapes as jq does: quotes, backslashes, control characters
// and DEL; everything else, "/" and non-ASCII included, as it is.
func writeString(b *strings.Builder, s string) {
	b.WriteByte('"')
	for _, r := range s {
		switch r {
		case '"':
			b.WriteString(`\"`)
		case '\\':
			b.WriteString(`\\`)
		case '\n':
			b.WriteString(`\n`)
		case '\t':
			b.WriteString(`\t`)
		case '\r':
			b.WriteString(`\r`)
		case '\b':
			b.WriteString(`\b`)
		case '\f':
			b.WriteString(`\f`)
		default:
			if r < 0x20 || r == 0x7f {
				fmt.Fprintf(b, `\u%04x`, r)
			} else {
				b.WriteRune(r)
			}
		}
	}
	b.WriteByte('"')
}
