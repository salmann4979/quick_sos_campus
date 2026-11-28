const express = require("express");
const app = express();

const PORT = 3000;

app.use(express.json());

// Test API
app.get("/", (req, res) => {
  res.json({
    success: true,
    message: "Quick SOS Campus Backend is working!"
  });
});

// SOS API
app.post("/api/sos", (req, res) => {
  const { type, user } = req.body;

  console.log("🚨 SOS RECEIVED");
  console.log("Type:", type);
  console.log("User:", user);

  res.json({
    success: true,
    message: "SOS request received successfully!",
    type: type
  });
});

app.listen(PORT, () => {
  console.log(`Server running at http://localhost:${PORT}`);
});