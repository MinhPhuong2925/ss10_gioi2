-- 1. Tạo bảng products và orders

CREATE TABLE products (
    id SERIAL PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    stock INT DEFAULT 0 CHECK (stock >= 0) -- Tồn kho, đảm bảo không âm
);

CREATE TABLE orders (
    id SERIAL PRIMARY KEY,
    product_id INT REFERENCES products(id) NOT NULL,
    quantity INT NOT NULL CHECK (quantity > 0)
);


-- 2. Sinh viên viết Function Trigger bằng PL/pgSQL
CREATE OR REPLACE FUNCTION update_stock_on_order()
RETURNS TRIGGER AS $$
DECLARE
    v_stock_difference INT;
    v_new_stock INT;
BEGIN
    -- Xử lý các loại thao tác (INSERT, UPDATE, DELETE) trên bảng orders
    
    IF (TG_OP = 'INSERT') THEN
        -- Tình huống 1: Khi có đơn hàng mới (INSERT) -> Trừ tồn kho
        
        -- Lấy số lượng tồn kho hiện tại và tính tồn kho mới
        SELECT stock - NEW.quantity
        INTO v_new_stock
        FROM products
        WHERE id = NEW.product_id
        FOR UPDATE; -- Khóa dòng để tránh tình trạng race condition
        
        -- Kiểm tra nếu tồn kho sau khi trừ bị âm (vượt quá giới hạn)
        IF v_new_stock < 0 THEN
            RAISE EXCEPTION 'Lỗi tồn kho: Sản phẩm ID % không đủ hàng (cần %, còn lại %)', 
                            NEW.product_id, NEW.quantity, NEW.quantity + v_new_stock;
        END IF;
        
        -- Cập nhật tồn kho
        UPDATE products
        SET stock = v_new_stock
        WHERE id = NEW.product_id;
        
        RETURN NEW;
        
    ELSIF (TG_OP = 'UPDATE') THEN
        -- Tình huống 2: Khi đơn hàng bị sửa (UPDATE quantity) -> Cập nhật tồn kho
        
        -- Chỉ xử lý nếu cột quantity thực sự thay đổi
        IF OLD.quantity IS DISTINCT FROM NEW.quantity THEN
            -- Tính toán chênh lệch tồn kho: 
            -- (OLD.quantity - NEW.quantity)
            -- Nếu số lượng tăng (NEW > OLD), chênh lệch là âm (trừ thêm kho)
            -- Nếu số lượng giảm (NEW < OLD), chênh lệch là dương (trả lại kho)
            v_stock_difference := OLD.quantity - NEW.quantity;
            
            -- Lấy tồn kho hiện tại và tính tồn kho mới
            SELECT stock + v_stock_difference
            INTO v_new_stock
            FROM products
            WHERE id = NEW.product_id
            FOR UPDATE; -- Khóa dòng
            
            -- Kiểm tra nếu tồn kho mới bị âm
            IF v_new_stock < 0 THEN
                RAISE EXCEPTION 'Lỗi tồn kho: Cập nhật đơn hàng khiến sản phẩm ID % bị âm kho.', NEW.product_id;
            END IF;
            
            -- Cập nhật tồn kho
            UPDATE products
            SET stock = v_new_stock
            WHERE id = NEW.product_id;
        END IF;
        
        RETURN NEW;
        
    ELSIF (TG_OP = 'DELETE') THEN
        -- Tình huống 3: Khi đơn hàng bị xóa (DELETE) -> Trả lại số lượng vào tồn kho
        
        -- Trả lại số lượng vào tồn kho
        UPDATE products
        SET stock = stock + OLD.quantity
        WHERE id = OLD.product_id;
        
        RETURN OLD;
        
    END IF;
    
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;


-- 3. Tạo Trigger gắn với bảng orders
CREATE OR REPLACE TRIGGER trg_inventory_update
AFTER INSERT OR UPDATE OR DELETE ON orders
FOR EACH ROW
EXECUTE FUNCTION update_stock_on_order();


-- 4. Thực hành insert/update/delete đơn hàng và kiểm tra tồn kho products
--------------------------------------------------------------------------------

-- DỮ LIỆU BAN ĐẦU: Chèn sản phẩm vào kho
RAISE NOTICE '--- BƯỚC 1: CHÈN DỮ LIỆU SẢN PHẨM BAN ĐẦU ---';
INSERT INTO products (name, stock) VALUES
('Laptop Dell ABC', 100),  -- ID 1
('Monitor 27-inch', 50);   -- ID 2

SELECT * FROM products ORDER BY id;


-- THỰC HÀNH A: INSERT đơn hàng (Trừ tồn kho)
RAISE NOTICE '--- BƯỚC 2: INSERT ĐƠN HÀNG (Laptop 5 chiếc, Monitor 10 chiếc) ---';
-- Laptop Dell (ID 1), đặt 5 chiếc
INSERT INTO orders (product_id, quantity) VALUES (1, 5); 
-- Monitor (ID 2), đặt 10 chiếc
INSERT INTO orders (product_id, quantity) VALUES (2, 10); 

RAISE NOTICE 'KIỂM TRA TỒN KHO SAU INSERT:';
-- Stock mới: Laptop (100-5=95), Monitor (50-10=40)
SELECT * FROM products ORDER BY id;


-- THỰC HÀNH B: UPDATE đơn hàng (Thay đổi số lượng)
RAISE NOTICE '--- BƯỚC 3: UPDATE ĐƠN HÀNG (Tăng số lượng Laptop từ 5 lên 8) ---';
-- Lấy ID đơn hàng Laptop (ID 1)
DECLARE
    v_order_id INT;
BEGIN
    SELECT id INTO v_order_id FROM orders WHERE product_id = 1 LIMIT 1;

    -- Update từ 5 lên 8 (Tăng 3 chiếc -> Trừ thêm 3 kho)
    UPDATE orders
    SET quantity = 8
    WHERE id = v_order_id;
END $$;

RAISE NOTICE 'KIỂM TRA TỒN KHO SAU UPDATE:';
-- Stock mới: Laptop (95-3=92), Monitor (40)
SELECT * FROM products ORDER BY id;


-- THỰC HÀNH C: DELETE đơn hàng (Trả lại tồn kho)
RAISE NOTICE '--- BƯỚC 4: DELETE ĐƠN HÀNG (Laptop, trả lại 8 chiếc) ---';
-- Xóa đơn hàng Laptop (ID 1)
DECLARE
    v_order_id INT;
BEGIN
    SELECT id INTO v_order_id FROM orders WHERE product_id = 1 LIMIT 1;
    DELETE FROM orders WHERE id = v_order_id;
END $$;

RAISE NOTICE 'KIỂM TRA TỒN KHO SAU DELETE:';
-- Stock mới: Laptop (92+8=100), Monitor (40)
SELECT * FROM products ORDER BY id;


-- THỰC HÀNH D: Trường hợp VƯỢT QUÁ TỒN KHO (Kiểm tra ràng buộc)
RAISE NOTICE '--- BƯỚC 5: THỬ INSERT VƯỢT QUÁ TỒN KHO (Laptop: 101 chiếc) ---';
-- Thử đặt 101 chiếc Laptop (tồn kho hiện tại là 100)
DO $$
BEGIN
    INSERT INTO orders (product_id, quantity) VALUES (1, 101);
EXCEPTION
    WHEN OTHERS THEN
        RAISE NOTICE 'EXCEPTION BỊ BẮT: %', SQLERRM;
        RAISE NOTICE 'Kiểm tra: Lệnh INSERT đã bị TRIGGER ngăn chặn.';
END $$;