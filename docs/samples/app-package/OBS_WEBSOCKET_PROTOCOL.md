# OBS WebSocket SDK Architecture

This document explains how the OBS WebSocket SDK works and how it communicates with OBS Studio.

## Overview

The OBS WebSocket SDK (`obs-sdk.js`) is a lightweight WebSocket client that implements the [OBS WebSocket 5.x protocol](https://github.com/obsproject/obs-websocket/blob/master/docs/generated/protocol.md). It provides a simple JavaScript interface for connecting to OBS Studio and controlling it via WebSocket.

## Protocol Basics

OBS WebSocket uses JSON messages over WebSocket with operation codes (op) to distinguish message types:

| Op Code | Name | Direction | Description |
|---------|------|-----------|-------------|
| 0 | Hello | Server → Client | Initial connection greeting |
| 1 | Identify | Client → Server | Authentication and capabilities |
| 2 | Identified | Server → Client | Successful authentication |
| 5 | Event | Server → Client | Server-initiated events |
| 6 | Request | Client → Server | Client requests |
| 7 | RequestResponse | Server → Client | Response to requests |

## Connection Flow

```
Client                              Server (OBS)
  │                                     │
  │  ──── WebSocket Connect ──────────► │
  │                                     │
  │  ──── Op 0: Hello ──────────────── │
  │         { obsWebSocketVersion,      │
  │           obsStudioVersion,         │
  │           authentication? }         │
  │                                     │
  │  ──── Op 1: Identify ─────────────► │
  │         { rpcVersion,               │
  │           eventSubscriptions,       │
  │           authentication? }         │
  │                                     │
  │  ──── Op 2: Identified ─────────── │
  │         { identified,                │
  │           sessionId }               │
  │                                     │
  │                                     │
  │  ──── Op 5: Events ─────────────── │
  │         { eventType, eventData }    │
  │                                     │
  │  ──── Op 6: Requests ─────────────► │
  │         { requestType,              │
  │           requestId,                │
  │           requestData }             │
  │                                     │
  │  ──── Op 7: RequestResponse ────── │
  │         { requestType,              │
  │           requestId,                │
  │           requestStatus,            │
  │           responseData }            │
  │                                     │
```

## Authentication

OBS WebSocket 5.x uses SHA256-based authentication:

```javascript
// Server sends (if password required):
{
  authentication: {
    salt: "randomSaltString",
    challenge: "randomChallengeString"
  }
}

// Client calculates:
const secret = sha256(password + salt)
const auth = sha256(secret + challenge)

// Client sends:
{
  authentication: auth
}
```

## Event Subscriptions

Clients subscribe to event categories using a bitmask:

| Bit | Value | Category | Events |
|-----|-------|----------|--------|
| 0 | 1 | General | General events |
| 1 | 2 | Scenes | Scene changes |
| 2 | 4 | Inputs | Input mute, volume changes |
| 3 | 8 | Transitions | Scene transitions |
| 4 | 16 | Outputs | Recording, streaming |
| 5 | 32 | SceneItems | Scene item changes |
| 6 | 64 | MediaInputs | Media playback |
| 7 | 128 | Vendors | Vendor events |
| 9 | 512 | UI | UI events |

**Our subscription:** `SUBSCRIPTION_ALL = 21` (1 + 4 + 16)
- General (1) - Basic events
- Inputs (4) - `InputMuteStateChanged`
- Outputs (16) - `RecordingStarted`, `RecordingStopped`, `StreamStarted`, `StreamStopped`

## Key Events

### InputMuteStateChanged

```json
{
  "eventType": "InputMuteStateChanged",
  "eventData": {
    "inputName": "Mic/Aux",
    "inputMuted": true
  }
}
```

### RecordingStarted / RecordingStopped

```json
{
  "eventType": "RecordingStarted",
  "eventData": {}
}
```

```json
{
  "eventType": "RecordingStopped",
  "eventData": {
    "outputDuration": 12345
  }
}
```

### StreamStarted / StreamStopped

```json
{
  "eventType": "StreamStarted",
  "eventData": {}
}
```

## Key Requests

### GetInputList

Request:
```json
{
  "op": 6,
  "d": {
    "requestType": "GetInputList",
    "requestId": "req-1"
  }
}
```

Response:
```json
{
  "op": 7,
  "d": {
    "requestType": "GetInputList",
    "requestId": "req-1",
    "requestStatus": {
      "result": true,
      "code": 100
    },
    "responseData": {
      "inputs": [
        {
          "inputName": "Mic/Aux",
          "inputKind": "coreaudio_input_capture",
          "inputUuid": "..."
        }
      ]
    }
  }
}
```

### SetInputMute

Request:
```json
{
  "op": 6,
  "d": {
    "requestType": "SetInputMute",
    "requestId": "req-2",
    "requestData": {
      "inputName": "Mic/Aux",
      "inputMuted": true
    }
  }
}
```

### StartRecord / StopRecord

Request:
```json
{
  "op": 6,
  "d": {
    "requestType": "StartRecord",
    "requestId": "req-3"
  }
}
```

## SDK Architecture

```
─────────────────────────────────────────────────────────────
│                     OBSWebSocket Class                       │
│                                                              │
│  ─────────────────────────────────────────────────────   │
│  │ Properties                                            │   │
│  │ - host, port, password                               │   │
│  │ - ws (WebSocket instance)                            │   │
│  │ - identified (connection state)                      │   │
│  │ - pendingRequests (Map for request/response)         │   │
│  │ - eventListeners (Map for event handlers)            │   │
│  │ - *Cb callbacks (mute, connection, etc.)             │   │
│  └─────────────────────────────────────────────────────   │
│                                                              │
│  ─────────────────────────────────────────────────────   │
│  │ Methods                                               │   │
│  │                                                       │   │
│  │ connect()                                             │   │
│  │   ├─► Creates WebSocket                              │   │
│  │   ├─► Handles Op 0 (Hello)                           │   │
│  │   ├─► Generates auth if needed                       │   │
│  │   └─► Sends Op 1 (Identify)                          │   │
│  │                                                       │   │
│  │ handleHello()                                         │   │
│  │   └─► Sets event subscriptions                       │   │
│  │                                                       │   │
│  │ handleEvent()                                         │   │
│  │   ├─► InputMuteStateChanged → muteStatusChangeCb     │   │
│  │   ├─► RecordingStarted/Stopped → recordingCb         │   │
│  │   ├─► StreamStarted/Stopped → streamingCb            │   │
│  │   └─► Emits to event listeners                       │   │
│  │                                                       │   │
│  │ call(requestType, data)                              │   │
│  │   ├─► Sends Op 6 (Request)                           │   │
│  │   ├─► Waits for Op 7 (Response)                      │   │
│  │   └─► Resolves/rejects promise                       │   │
│  │                                                       │   │
│  │ on(event, listener) / emit(event, data)              │   │
│  │   └─► Event emitter pattern                          │   │
│  │                                                       │   │
│  └─────────────────────────────────────────────────────   │
│                                                              │
└─────────────────────────────────────────────────────────────
```

## Callback System

The SDK provides two callback systems:

### 1. Named Callbacks (Simple)

```javascript
obs.onConnectionChange(status => { ... })
obs.onMuteStatusChange(status => { ... })
obs.onRecordingStatusChange(status => { ... })
obs.onStreamingStatusChange(status => { ... })
```

### 2. Event Listeners (Flexible)

```javascript
obs.on('InputMuteStateChanged', data => { ... })
obs.on('RecordingStarted', () => { ... })
obs.on('*', event => { ... })  // Catch-all
```

## Request/Response Flow

```
─────────────────────────────────────────────────────────────
│                      call() Method                           │
│                                                              │
│  1. Generate unique requestId                               │
│  2. Create promise with timeout                             │
│  3. Store promise in pendingRequests                        │
│  4. Send WebSocket message (Op 6)                           │
│  5. Wait for response (Op 7)                                │
│  6. Match requestId                                         │
│  7. Resolve/reject promise                                  │
│  8. Clean up                                                │
└─────────────────────────────────────────────────────────────
```

```javascript
async call(requestType, requestData) {
  const requestId = `req-${++this.messageId}`
  
  return new Promise((resolve, reject) => {
    const timeout = setTimeout(() => {
      this.pendingRequests.delete(requestId)
      reject(new Error(`Request timeout: ${requestType}`))
    }, 10000)
    
    this.pendingRequests.set(requestId, { resolve, reject, timeout })
    
    this.ws.send(JSON.stringify({
      op: 6,
      d: { requestType, requestId, requestData }
    }))
  })
}
```

## Error Handling

```javascript
// Connection errors
ws.on('error', (err) => {
  this.updateConnectionStatus('error')
  reject(err)
})

// Request failures
handleResponse(data) {
  if (!data.requestStatus.result) {
    pending.reject(new Error(`${data.requestType} failed: ${comment}`))
  }
}

// Timeout handling
const timeout = setTimeout(() => {
  pending.reject(new Error(`Request timeout`))
}, 10000)
```

## Integration with Runner

The runner.js uses the SDK like this:

```javascript
const OBSWebSocket = require('../common/obs/obs-sdk')

// Create client
const obs = new OBSWebSocket({
  host: 'localhost',
  port: 4455,
  password: 'password',
  debug: true
})

// Set up callbacks
obs.onMuteStatusChange(status => {
  // Forward to controller via IPC
  process.send({ type: 'muteStatusChanged', status })
})

obs.onRecordingStatusChange(status => {
  process.send({ type: 'recordingStatusChanged', status })
})

// Connect
await obs.connect()

// Make requests
await obs.setInputMute('Mic/Aux', true)
const status = await obs.getInputMute('Mic/Aux')
```

## Debug Logging

Enable debug mode to see all WebSocket traffic:

```javascript
const obs = new OBSWebSocket({
  debug: true  // Enables console.log statements
})
```

Output includes:
- `[OBS] Connected`
- `[OBS] Received Op: 0`
- `[OBS] Identified`
- `[OBS] Request: GetInputList`
- `[OBS] Event: InputMuteStateChanged`

## Platform Differences

### macOS
- Uses `coreaudio_input_capture` for audio inputs
- OBS WebSocket works reliably

### Windows
- Uses `wasapi_input_capture` for audio inputs
- May need different input detection logic

### Linux
- Not currently implemented
- Would use similar patterns to macOS

## Security Notes

1. **Password** - Default password should be changed in production
2. **Network** - WebSocket runs over unencrypted connection by default
3. **Isolation** - Runner runs in separate process for security

## References

- [OBS WebSocket Protocol Documentation](https://github.com/obsproject/obs-websocket/blob/master/docs/generated/protocol.md)
- [OBS WebSocket GitHub Repository](https://github.com/obsproject/obs-websocket)
- [OBS Studio](https://obsproject.com/)