from fastapi import WebSocket


class WebSocketManager:
    def __init__(self):
        self.connections: dict[int, set[WebSocket]] = {}

    async def connect(self, websocket: WebSocket, user_id: int):
        await websocket.accept()
        self.connections.setdefault(user_id, set()).add(websocket)

    def disconnect(self, websocket: WebSocket, user_id: int):
        connections = self.connections.get(user_id)
        if not connections:
            return
        connections.discard(websocket)
        if not connections:
            self.connections.pop(user_id, None)

    async def broadcast(self, message: dict, user_id: int):
        connections = self.connections.get(user_id, set())
        dead = set()
        for ws in connections:
            try:
                await ws.send_json(message)
            except Exception:
                dead.add(ws)
        for ws in dead:
            connections.discard(ws)
        if not connections:
            self.connections.pop(user_id, None)


ws_manager = WebSocketManager()
