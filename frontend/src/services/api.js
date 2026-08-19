import axios from 'axios';

const API_BASE_URL = 'http://localhost:8081/api';

const api = axios.create({
  baseURL: API_BASE_URL,
  headers: {
    'Content-Type': 'application/json',
  },
});

// Request interceptor for API authentication
api.interceptors.request.use(
  (config) => {
    const token = localStorage.getItem('budget_token');
    if (token) {
      config.headers.Authorization = `Bearer ${token}`;
    }
    return config;
  },
  (error) => Promise.reject(error)
);

export const authService = {
  login: (email, password) => api.post('/auth/login', { email, password }),
  register: (name, email, password) => api.post('/auth/register', { name, email, password }),
};

export const transactionService = {
  getAll: () => api.get('/transactions'),
  getByMonth: (year, month) => api.get(`/transactions/month/${year}/${month}`),
  create: (data) => api.post('/transactions', data),
  update: (id, data) => api.put(`/transactions/${id}`, data),
  delete: (id) => api.delete(`/transactions/${id}`),
};

export const categoryService = {
  getAll: () => api.get('/categories'),
  create: (data) => api.post('/categories', data),
  delete: (id) => api.delete(`/categories/${id}`),
};

export const budgetService = {
  getByMonth: (year, month) => api.get(`/budgets/${year}/${month}`),
  upsert: (data) => api.post('/budgets', data),
  delete: (id) => api.delete(`/budgets/${id}`),
};

export const dashboardService = {
  getStats: (year, month) => api.get(`/dashboard/stats/${year}/${month}`),
  getTrend: () => api.get('/dashboard/trend'),
};

export default api;
