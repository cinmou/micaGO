package relaydb

import (
	"context"
	"strings"
	"time"
)

type DailyMessageStat struct {
	Date     string `json:"date"`
	Incoming int    `json:"incoming"`
	Outgoing int    `json:"outgoing"`
}

type TopContactStat struct {
	ChatGUID      string `json:"chatGuid"`
	DisplayName   string `json:"displayName"`
	Identifier    string `json:"identifier"`
	IsGroup       bool   `json:"isGroup"`
	MessageCount  int    `json:"messageCount"`
	IncomingCount int    `json:"incomingCount"`
	OutgoingCount int    `json:"outgoingCount"`
	LastMessageAt int64  `json:"lastMessageAt"`
}

type ServerMessageStats struct {
	Days          int                `json:"days"`
	TodayCount    int                `json:"todayCount"`
	PeriodTotal   int                `json:"periodTotal"`
	IncomingCount int                `json:"incomingCount"`
	OutgoingCount int                `json:"outgoingCount"`
	ActiveChats   int                `json:"activeChats"`
	Daily         []DailyMessageStat `json:"daily"`
	TopContacts   []TopContactStat   `json:"topContacts"`
}

// GetMessageStats returns daily message volume and top active chats over the
// last `days` local calendar days (inclusive of today).
func (db *DB) GetMessageStats(ctx context.Context, days int) (ServerMessageStats, error) {
	return db.GetMessageStatsAt(ctx, days, time.Now())
}

func (db *DB) GetMessageStatsAt(ctx context.Context, days int, now time.Time) (ServerMessageStats, error) {
	if days <= 0 {
		days = 7
	}
	if days > 90 {
		days = 90
	}

	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return ServerMessageStats{}, err
	}
	svcSQL, svcArgs := serviceFilterSQL("m", settings)

	loc := now.Location()
	todayStart := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, loc)
	windowStart := todayStart.AddDate(0, 0, -(days - 1))
	windowStartMs := windowStart.UnixMilli()
	todayStartMs := todayStart.UnixMilli()

	daily := make([]DailyMessageStat, days)
	dateIndex := make(map[string]int, days)
	for i := 0; i < days; i++ {
		d := windowStart.AddDate(0, 0, i).Format("2006-01-02")
		daily[i] = DailyMessageStat{Date: d}
		dateIndex[d] = i
	}

	stats := ServerMessageStats{
		Days:        days,
		Daily:       daily,
		TopContacts: []TopContactStat{},
	}

	// 1. Daily volume & totals.
	msgQuery := `
SELECT m.date_created, COALESCE(m.is_from_me, 0)
FROM messages m
WHERE m.date_created >= ?
  AND COALESCE(m.is_debug_only, 0) = 0
  AND COALESCE(m.is_reaction, 0) = 0
  AND ` + svcSQL + `;`
	msgArgs := append([]any{windowStartMs}, svcArgs...)
	rows, err := db.sqlDB.QueryContext(ctx, msgQuery, msgArgs...)
	if err != nil {
		return ServerMessageStats{}, err
	}
	for rows.Next() {
		var dateCreated int64
		var isFromMe int
		if err := rows.Scan(&dateCreated, &isFromMe); err != nil {
			rows.Close()
			return ServerMessageStats{}, err
		}
		dayKey := time.UnixMilli(dateCreated).In(loc).Format("2006-01-02")
		idx, ok := dateIndex[dayKey]
		if !ok {
			continue
		}
		stats.PeriodTotal++
		if dateCreated >= todayStartMs {
			stats.TodayCount++
		}
		if isFromMe != 0 {
			stats.OutgoingCount++
			stats.Daily[idx].Outgoing++
		} else {
			stats.IncomingCount++
			stats.Daily[idx].Incoming++
		}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return ServerMessageStats{}, err
	}
	rows.Close()

	// 2. Active chat count & top 5 most active contacts/chats in the window.
	topQuery := `
SELECT m.chat_guid,
       COALESCE(c.display_name, ''),
       COALESCE(c.chat_identifier, ''),
       COALESCE(c.style, 0),
       COALESCE(c.participant_count, 0),
       COUNT(*) AS total_count,
       SUM(CASE WHEN COALESCE(m.is_from_me, 0) = 0 THEN 1 ELSE 0 END) AS incoming_count,
       SUM(CASE WHEN COALESCE(m.is_from_me, 0) = 1 THEN 1 ELSE 0 END) AS outgoing_count,
       MAX(m.date_created) AS last_message_at
FROM messages m
LEFT JOIN chats c ON c.guid = m.chat_guid
WHERE m.date_created >= ?
  AND COALESCE(m.chat_guid, '') != ''
  AND COALESCE(m.is_debug_only, 0) = 0
  AND COALESCE(m.is_reaction, 0) = 0
  AND ` + svcSQL + `
GROUP BY m.chat_guid
ORDER BY total_count DESC, last_message_at DESC;`
	topArgs := append([]any{windowStartMs}, svcArgs...)
	topRows, err := db.sqlDB.QueryContext(ctx, topQuery, topArgs...)
	if err != nil {
		return ServerMessageStats{}, err
	}
	defer topRows.Close()

	const maxTopContacts = 5
	for topRows.Next() {
		var item TopContactStat
		var style, participantCount int
		if err := topRows.Scan(
			&item.ChatGUID,
			&item.DisplayName,
			&item.Identifier,
			&style,
			&participantCount,
			&item.MessageCount,
			&item.IncomingCount,
			&item.OutgoingCount,
			&item.LastMessageAt,
		); err != nil {
			return ServerMessageStats{}, err
		}
		stats.ActiveChats++
		if len(stats.TopContacts) >= maxTopContacts {
			continue
		}
		item.DisplayName = strings.TrimSpace(item.DisplayName)
		item.Identifier = strings.TrimSpace(item.Identifier)
		if item.Identifier == "" {
			if parts := strings.Split(item.ChatGUID, ";"); len(parts) >= 3 {
				item.Identifier = strings.TrimSpace(parts[len(parts)-1])
			}
		}
		item.IsGroup = style == 43 || participantCount > 1 || strings.Contains(item.ChatGUID, ";+;")
		stats.TopContacts = append(stats.TopContacts, item)
	}
	if err := topRows.Err(); err != nil {
		return ServerMessageStats{}, err
	}
	return stats, nil
}
