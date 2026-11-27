require('dotenv').config();
const express = require('express');
const http = require('http');
const cors = require('cors');
const { Server } = require('socket.io');
const path = require('path');
const fs = require('fs');
const { PrismaClient } = require('@prisma/client');

// Khởi tạo 1 kết nối Prisma duy nhất cho toàn bộ server (tránh tràn kết nối TiDB Cloud)
const prisma = new PrismaClient();

const { getProducts, createProduct, updateProduct, deleteProduct } = require('./controllers/productController');
const { getInvoices, getShiftSummary } = require('./controllers/reportController');
const {
  createOrUpdateInvoice,
  transferTable,
  splitAndPayInvoice,
  payInvoice,
  getRevenueReport,
  getActiveInvoices
} = require('./controllers/invoiceController');

const app = express();
app.use(cors());
app.use(express.json());

// Khởi tạo HTTP server và nhúng Socket.io
const server = http.createServer(app);
const io = new Server(server, {
  cors: {
    origin: "*",
    methods: ["GET", "POST", "PUT", "DELETE"]
  }
});

// --- LẮNG NGHE KẾT NỐI REAL-TIME ---
io.on('connection', (socket) => {
  console.log(`[+] Thiết bị mới kết nối: ${socket.id}`);

  socket.on('disconnect', () => {
    console.log(`[-] Thiết bị ngắt kết nối: ${socket.id}`);
  });

  // 1. TRẠM TRUNG CHUYỂN IN ẤN (Gửi tới máy Sunmi T2 tại quầy)
  socket.on('request_print_bill', (data) => {
    io.emit('execute_print_bill', data);
  });

  socket.on('request_print_temp_bill', (data) => {
    io.emit('execute_print_temp_bill', data);
  });

  socket.on('request_print_shift_end', (data) => {
    io.emit('execute_print_shift_end', data);
  });

  // 2. ĐỒNG BỘ HÓA ĐƠN REAL-TIME
  socket.on('request_sync_invoices', async () => {
    try {
      const activeInvoices = await prisma.invoice.findMany({
        where: { status: 'PENDING' },
        include: { table: true, details: true }
      });
      socket.emit('sync_data_response', { success: true, data: activeInvoices });
    } catch (error) {
      console.error("Lỗi đồng bộ qua Socket:", error);
    }
  });

  socket.on('trigger_global_sync', async () => {
    try {
      const activeInvoices = await prisma.invoice.findMany({
        where: { status: 'PENDING' },
        include: { table: true, details: true }
      });
      io.emit('sync_data_response', { success: true, data: activeInvoices });
    } catch (error) {
      console.error("Lỗi đồng bộ toàn cục:", error);
    }
  });
});

// --- API HEALTH CHECK (Dành cho UptimeRobot giữ server thức 24/7) ---
app.get('/', (req, res) => {
  res.status(200).json({
    success: true,
    service: 'Sam Cafe Backend API',
    status: 'ONLINE',
    timestamp: new Date().toISOString()
  });
});

// --- API ENDPOINTS ---
app.post('/api/invoices', (req, res) => {
  const receivedId = req.body.tableId;
  const table = tables.find(t => t.id.toLowerCase() === receivedId.toLowerCase() || t.name === receivedId);

  if (table) {
    table.status = 'có khách';
  }

  createOrUpdateInvoice(req, res, io);
});

app.post('/api/invoices/transfer', (req, res) => transferTable(req, res, io));
app.post('/api/invoices/split-pay', (req, res) => splitAndPayInvoice(req, res, io));
app.post('/api/invoices/pay', (req, res) => payInvoice(req, res, io));

app.post('/api/products', createProduct);
app.get('/api/products', getProducts);
app.put('/api/products/:id', updateProduct);
app.delete('/api/products/:id', deleteProduct);

app.post('/api/invoices/active', getActiveInvoices);
app.get('/api/invoices', getInvoices);
app.get('/api/shift-summary', getShiftSummary);
app.get('/api/revenue-report', getRevenueReport);

// --- DANH SÁCH BÀN MẶC ĐỊNH ---
let tables = [
  ...Array.from({ length: 18 }, (_, i) => ({ id: `s${i + 1}`, name: `S${i + 1}`, status: 'trống' })),
  ...Array.from({ length: 4 }, (_, i) => ({ id: `v${i + 1}`, name: `V${i + 1}`, status: 'trống' })),
  ...Array.from({ length: 4 }, (_, i) => ({ id: `n${i + 1}`, name: `N${i + 1}`, status: 'trống' })),
];

// --- QUẢN LÝ TÀI KHOẢN (user.json) ---
const usersFilePath = path.join(__dirname, 'user.json');

const getUsersFromFile = () => {
  try {
    const data = fs.readFileSync(usersFilePath, 'utf8');
    return JSON.parse(data);
  } catch (error) {
    return [];
  }
};

const saveUsersToFile = (users) => {
  fs.writeFileSync(usersFilePath, JSON.stringify(users, null, 2), 'utf8');
};

app.post('/api/login', (req, res) => {
  const { username, password } = req.body;
  const users = getUsersFromFile();
  const user = users.find(u => u.username === username && u.password === password);

  if (user) {
    res.status(200).json({ success: true, role: user.role });
  } else {
    res.status(401).json({ success: false, message: 'Sai tài khoản hoặc mật khẩu' });
  }
});

app.post('/api/change-password', (req, res) => {
  const { username, oldPassword, newPassword } = req.body;
  let users = getUsersFromFile();
  const userIndex = users.findIndex(u => u.username === username && u.password === oldPassword);

  if (userIndex !== -1) {
    users[userIndex].password = newPassword;
    saveUsersToFile(users);
    res.status(200).json({ success: true, message: 'Đổi mật khẩu thành công' });
  } else {
    res.status(401).json({ success: false, message: 'Sai thông tin hoặc mật khẩu cũ' });
  }
});

app.post('/api/admin/reset-staff-password', (req, res) => {
  const { staffUsername, newPassword } = req.body;
  try {
    let users = getUsersFromFile();
    const userIndex = users.findIndex(u => u.username === staffUsername);

    if (userIndex !== -1) {
      users[userIndex].password = newPassword;
      saveUsersToFile(users);
      res.status(200).json({ success: true, message: 'Đã cấp lại mật khẩu mới cho nhân viên!' });
    } else {
      res.status(404).json({ success: false, message: 'Không tìm thấy tài khoản nhân viên này' });
    }
  } catch (error) {
    console.error("Lỗi reset password:", error);
    res.status(500).json({ success: false, message: 'Lỗi server khi đổi mật khẩu' });
  }
});

// --- API BÀN (TABLES) ---
app.get('/api/tables', (req, res) => {
  res.status(200).json({ success: true, data: tables });
});

app.post('/api/tables', (req, res) => {
  const { name } = req.body;
  if (!name) return res.status(400).json({ success: false, message: 'Tên bàn không được trống' });

  const newId = 'table_' + Date.now();
  const newTable = { id: newId, name: name, status: 'trống' };
  tables.push(newTable);

  io.emit('new_table_added', newTable);
  res.status(200).json({ success: true, data: newTable });
});

app.put('/api/tables/:id', (req, res) => {
  const { id } = req.params;
  const { name } = req.body;

  const table = tables.find(t => t.id === id);
  if (table) {
    table.name = name;
    io.emit('table_renamed', table);
    res.status(200).json({ success: true, data: table });
  } else {
    res.status(404).json({ success: false, message: 'Không tìm thấy bàn' });
  }
});

app.delete('/api/tables/:id', (req, res) => {
  const { id } = req.params;
  const index = tables.findIndex(t => t.id === id);
  if (index !== -1) {
    const deletedTable = tables.splice(index, 1)[0];
    io.emit('table_deleted', deletedTable);
    res.status(200).json({ success: true, message: 'Đã xóa bàn thành công', data: deletedTable });
  } else {
    res.status(404).json({ success: false, message: 'Không tìm thấy bàn cần xóa' });
  }
});

// --- KHỞI CHẠY SERVER ---
const PORT = process.env.PORT || 3000;
server.listen(PORT, () => {
  console.log(`🚀 Server Backend Sam Cafe đang chạy tại port ${PORT}`);
});