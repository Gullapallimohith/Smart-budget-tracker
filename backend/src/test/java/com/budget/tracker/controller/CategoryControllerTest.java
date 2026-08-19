package com.budget.tracker.controller;

import com.budget.tracker.model.Category;
import com.budget.tracker.model.Category.CategoryType;
import com.budget.tracker.model.User;
import com.budget.tracker.repository.BudgetRepository;
import com.budget.tracker.repository.CategoryRepository;
import com.budget.tracker.repository.TransactionRepository;
import com.budget.tracker.repository.UserRepository;
import com.budget.tracker.security.JwtUtil;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.context.ActiveProfiles;
import org.springframework.test.web.servlet.MockMvc;

import java.util.Map;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
@ActiveProfiles("h2")
class CategoryControllerTest {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private UserRepository userRepo;

    @Autowired
    private CategoryRepository catRepo;

    @Autowired
    private TransactionRepository txRepo;

    @Autowired
    private BudgetRepository budgetRepo;

    @Autowired
    private JwtUtil jwtUtil;

    @Autowired
    private ObjectMapper objectMapper;

    private User testUser;
    private String token;

    @BeforeEach
    void setUp() {
        txRepo.deleteAll();
        budgetRepo.deleteAll();
        catRepo.deleteAll();
        userRepo.deleteAll();

        testUser = userRepo.save(User.builder()
                .name("Cat User")
                .email("cat@example.com")
                .password("password")
                .build());
        token = jwtUtil.generateToken(testUser.getEmail(), testUser.getId());
    }

    @Test
    void testGetAllCategories() throws Exception {
        catRepo.save(Category.builder()
                .name("Groceries")
                .type(CategoryType.EXPENSE)
                .user(testUser)
                .build());

        mockMvc.perform(get("/api/categories")
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$[0].name").value("Groceries"));
    }

    @Test
    void testCreateCategory() throws Exception {
        Map<String, Object> body = Map.of(
                "name", "Freelance",
                "icon", "💼",
                "color", "#10b981",
                "type", "INCOME"
        );

        mockMvc.perform(post("/api/categories")
                .header("Authorization", "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content(objectMapper.writeValueAsString(body)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.name").value("Freelance"))
                .andExpect(jsonPath("$.type").value("INCOME"));
    }

    @Test
    void testDeleteCategory() throws Exception {
        Category cat = catRepo.save(Category.builder()
                .name("Subscriptions")
                .type(CategoryType.EXPENSE)
                .user(testUser)
                .build());

        mockMvc.perform(delete("/api/categories/" + cat.getId())
                .header("Authorization", "Bearer " + token))
                .andExpect(status().isNoContent());
    }
}
