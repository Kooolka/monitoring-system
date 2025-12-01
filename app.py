from flask import Flask
import os
import time

app = Flask(__name__)

# Глобальная переменная для отслеживания времени запуска
start_time = time.time()

@app.route('/')
def hello_world():
    """Основной endpoint, возвращающий Hello World!"""
    return 'Hello World!'

@app.route('/health')
def health_check():
    """Endpoint для проверки здоровья приложения"""
    uptime = time.time() - start_time
    return {
        'status': 'healthy',
        'uptime': round(uptime, 2),
        'timestamp': time.strftime('%Y-%m-%d %H:%M:%S')
    }

if __name__ == '__main__':
    # Параметры запуска из переменных окружения с значениями по умолчанию
    host = os.getenv('APP_HOST', '0.0.0.0')
    port = int(os.getenv('APP_PORT', '5000'))
    debug = os.getenv('APP_DEBUG', 'False').lower() == 'true'
    
    print(f"Starting web application on {host}:{port}")
    app.run(host=host, port=port, debug=debug)