package realtime

import (
	"encoding/json"
	"testing"
)

func TestEventJSON(t *testing.T) {
	payload, err := json.Marshal(Event{
		Type: "message:new",
		Data: map[string]any{"guid": "msg-1"},
	})
	if err != nil {
		t.Fatal(err)
	}

	if string(payload) != `{"type":"message:new","data":{"guid":"msg-1"}}` {
		t.Fatalf("unexpected json %s", payload)
	}
}

func TestConnectionUpdatedEventIncludesBothRevisionKeys(t *testing.T) {
	payload, err := json.Marshal(ConnectionUpdatedEvent("rev123", "config"))
	if err != nil {
		t.Fatal(err)
	}
	want := `{"type":"connection:updated","data":{"connectionRevision":"rev123","configRevision":"rev123","reason":"config"}}`
	if string(payload) != want {
		t.Fatalf("got %s, want %s", payload, want)
	}
}
