package realtime

type Event struct {
	Type string `json:"type"`
	Data any    `json:"data"`
}

type ConnectionUpdatedData struct {
	ConnectionRevision string `json:"connectionRevision,omitempty"`
	ConfigRevision     string `json:"configRevision,omitempty"`
	Reason             string `json:"reason,omitempty"`
}

func ConnectionUpdatedEvent(revision, reason string) Event {
	return Event{
		Type: "connection:updated",
		Data: ConnectionUpdatedData{
			ConnectionRevision: revision,
			ConfigRevision:     revision,
			Reason:             reason,
		},
	}
}

type SendPendingData struct {
	TempGUID string `json:"tempGuid"`
	ChatGUID string `json:"chatGuid"`
}

func SendPendingEvent(tempGUID, chatGUID string) Event {
	return Event{
		Type: "send:pending",
		Data: SendPendingData{
			TempGUID: tempGUID,
			ChatGUID: chatGUID,
		},
	}
}

type SendMatchData struct {
	TempGUID string `json:"tempGuid"`
	Message  any    `json:"message"`
	Late     bool   `json:"late,omitempty"`
}

func SendMatchEvent(tempGUID string, message any, late bool) Event {
	return Event{
		Type: "send:match",
		Data: SendMatchData{
			TempGUID: tempGUID,
			Message:  message,
			Late:     late,
		},
	}
}

type SendErrorData struct {
	TempGUID             string `json:"tempGuid"`
	ChatGUID             string `json:"chatGuid"`
	Code                 string `json:"code"`
	Message              string `json:"message"`
	Text                 string `json:"text,omitempty"`
	Recoverable          bool   `json:"recoverable,omitempty"`
	AppleScriptSucceeded bool   `json:"appleScriptSucceeded,omitempty"`
	State                string `json:"state,omitempty"`
}

func SendErrorEvent(data SendErrorData) Event {
	return Event{
		Type: "send:error",
		Data: data,
	}
}

type RevisionData struct {
	Revision int64 `json:"revision"`
}

func RevisionEvent(eventType string, revision int64) Event {
	return Event{
		Type: eventType,
		Data: RevisionData{Revision: revision},
	}
}

type ContactsUpdatedData struct {
	Revision    int64 `json:"revision"`
	SyncEnabled bool  `json:"syncEnabled"`
}

func ContactsUpdatedEvent(revision int64, syncEnabled bool) Event {
	return Event{
		Type: "contacts:updated",
		Data: ContactsUpdatedData{
			Revision:    revision,
			SyncEnabled: syncEnabled,
		},
	}
}

type MessageUpdateData struct {
	Message any      `json:"message"`
	Changed []string `json:"changed"`
}

func MessageUpdateEvent(message any, changed []string) Event {
	return Event{
		Type: "message:update",
		Data: MessageUpdateData{
			Message: message,
			Changed: changed,
		},
	}
}

type MessageUnsendData struct {
	GUID          string `json:"guid"`
	ChatGUID      string `json:"chatGuid"`
	DateRetracted *int64 `json:"dateRetracted"`
}

func MessageUnsendEvent(guid, chatGUID string, dateRetracted *int64) Event {
	return Event{
		Type: "message:unsend",
		Data: MessageUnsendData{
			GUID:          guid,
			ChatGUID:      chatGUID,
			DateRetracted: dateRetracted,
		},
	}
}

type CapabilitiesUpdatedData struct {
	MessageActions string `json:"messageActions"`
}

func CapabilitiesUpdatedEvent(state string) Event {
	return Event{
		Type: "capabilities:updated",
		Data: CapabilitiesUpdatedData{MessageActions: state},
	}
}
