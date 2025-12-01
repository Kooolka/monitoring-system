#  Загрузка конфигурации 
CONFIG_FILE="$(dirname "$0")/monitor.conf"
if [ -f "$CONFIG_FILE" ]; then
    source "$CONFIG_FILE"
else
    echo "$(date): ERROR - Configuration file $CONFIG_FILE not found" >&2
    exit 1
fi

# Функции логирования
log_message() {
    local level=$1
    local message=$2
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [$level] $message" | tee -a "$LOG_FILE"
    
    # Ротация логов
    if [ -f "$LOG_FILE" ] && [ $(stat -f%z "$LOG_FILE" 2>/dev/null || stat -c%s "$LOG_FILE") -gt $MAX_LOG_SIZE ]; then
        mv "$LOG_FILE" "${LOG_FILE}.old"
        touch "$LOG_FILE"
        # Удаление старых логов
        find "$(dirname "$LOG_FILE")" -name "$(basename "$LOG_FILE")*" -mtime +$LOG_RETENTION_DAYS -delete
    fi
}

# Функция проверки здоровья приложения
check_application_health() {
    local response
    local status
    
    log_message "INFO" "Checking application health at $HEALTH_CHECK_URL"
    
    # Проверка доступности эндпоинт здоровья
    response=$(curl -s -m $HEALTH_CHECK_TIMEOUT "$HEALTH_CHECK_URL" 2>/dev/null)
    status=$?
    
    if [ $status -eq 0 ]; then
        # Проверка содержимого ответа
        if echo "$response" | grep -q "$EXPECTED_RESPONSE"; then
            log_message "INFO" "Application is healthy"
            return 0
        else
            log_message "WARNING" "Application responded but with unexpected content: $response"
            return 1
        fi
    else
        log_message "ERROR" "Application health check failed with curl exit code: $status"
        return 1
    fi
}

# Функция проверки процесса приложения 
check_application_process() {
    if [ -f "$APP_PID_FILE" ]; then
        local pid=$(cat "$APP_PID_FILE")
        if ps -p "$pid" > /dev/null 2>&1; then
            log_message "INFO" "Application process is running (PID: $pid)"
            return 0
        else
            log_message "WARNING" "PID file exists but process $pid is not running"
            rm -f "$APP_PID_FILE"
            return 1
        fi
    else
        log_message "WARNING" "PID file not found: $APP_PID_FILE"
        return 1
    fi
}

# Функция запуска приложения
start_application() {
    log_message "INFO" "Starting application..."
    
    # Проверка существования директории приложения
    if [ ! -d "$APP_DIR" ]; then
        log_message "ERROR" "Application directory $APP_DIR does not exist"
        return 1
    fi
    
    # Проверка существования скрипта приложения
    if [ ! -f "$APP_DIR/$APP_SCRIPT" ]; then
        log_message "ERROR" "Application script $APP_DIR/$APP_SCRIPT does not exist"
        return 1
    fi
    
    # Запуск приложения в фоновом режиме
    cd "$APP_DIR" || return 1
    nohup python3 "$APP_SCRIPT" >> "$APP_LOG_FILE" 2>&1 &
    local app_pid=$!
    
    # Сохранение PID
    echo "$app_pid" > "$APP_PID_FILE"
    
    # Даем приложению время на запуск
    sleep 5
    
    # Проверяем, запустился ли процесс
    if ps -p "$app_pid" > /dev/null 2>&1; then
        log_message "INFO" "Application started successfully (PID: $app_pid)"
        return 0
    else
        log_message "ERROR" "Failed to start application"
        rm -f "$APP_PID_FILE"
        return 1
    fi
}

# Функция остановки приложения
stop_application() {
    log_message "INFO" "Stopping application..."
    
    if [ -f "$APP_PID_FILE" ]; then
        local pid=$(cat "$APP_PID_FILE")
        if ps -p "$pid" > /dev/null 2>&1; then
            kill "$pid"
            local counter=0
            while ps -p "$pid" > /dev/null 2>&1 && [ $counter -lt 10 ]; do
                sleep 1
                counter=$((counter + 1))
            done
            
            if ps -p "$pid" > /dev/null 2>&1; then
                kill -9 "$pid"
                log_message "WARNING" "Application forcefully terminated (PID: $pid)"
            else
                log_message "INFO" "Application stopped gracefully (PID: $pid)"
            fi
        fi
        rm -f "$APP_PID_FILE"
    fi
}

# Функция перезапуска приложения
restart_application() {
    log_message "INFO" "Restarting application..."
    stop_application
    sleep 2
    start_application
}

# Основная логика мониторинга
main_monitor_loop() {
    local restart_attempts=0
    
    while true; do
        log_message "DEBUG" "Starting monitoring cycle"
        
        # Проверка процесса приложения
        if ! check_application_process; then
            log_message "ERROR" "Application process is not running"
            if [ $restart_attempts -lt $MAX_RESTART_ATTEMPTS ]; then
                restart_attempts=$((restart_attempts + 1))
                log_message "WARNING" "Attempting to restart application (attempt $restart_attempts/$MAX_RESTART_ATTEMPTS)"
                if start_application; then
                    restart_attempts=0
                    log_message "INFO" "Application restarted successfully"
                else
                    log_message "ERROR" "Failed to restart application"
                fi
            else
                log_message "CRITICAL" "Maximum restart attempts reached. Manual intervention required."
            fi
        # Проверка здоровья приложения
        elif ! check_application_health; then
            log_message "ERROR" "Application health check failed"
            if [ $restart_attempts -lt $MAX_RESTART_ATTEMPTS ]; then
                restart_attempts=$((restart_attempts + 1))
                log_message "WARNING" "Attempting to restart application due to health check failure (attempt $restart_attempts/$MAX_RESTART_ATTEMPTS)"
                restart_application
            else
                log_message "CRITICAL" "Maximum health check restart attempts reached"
            fi
        else
            # Сброс счетчика попыток при успешной работе
            if [ $restart_attempts -gt 0 ]; then
                log_message "INFO" "Application recovered, resetting restart attempts counter"
                restart_attempts=0
            fi
        fi
        
        # Ожидание до следующей проверки
        log_message "DEBUG" "Monitoring cycle completed, waiting $CHECK_INTERVAL seconds"
        sleep "$CHECK_INTERVAL"
    done
}

# Обработка сигналов
cleanup() {
    log_message "INFO" "Monitoring script stopped"
    exit 0
}

trap cleanup TERM INT

# Точка входа 
log_message "INFO" "Starting application monitor"
main_monitor_loop