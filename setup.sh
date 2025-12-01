set -e

# Конфигурация установки 
APP_USER="webapp"
APP_GROUP="webapp"
INSTALL_DIR="/opt/webapp"
SERVICE_NAME="webapp-monitor"

check_privileges() {
    if [ "$EUID" -ne 0 ]; then
        echo "This script must be run as root. Use sudo." >&2
        exit 1
    fi
}

install_dependencies() {
    echo "Installing system dependencies..."
    
    # Обновление пакетов
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update
        apt-get install -y python3 python3-pip curl
    elif command -v yum >/dev/null 2>&1; then
        yum update -y
        yum install -y python3 python3-pip curl
    else
        echo "Warning: Unsupported package manager. Please install Python3 and curl manually."
    fi
    
    # Установка Python зависимостей
    echo "Installing Python dependencies..."
    pip3 install flask
}

create_user() {
    if ! id "$APP_USER" &>/dev/null; then
        echo "Creating user $APP_USER..."
        useradd --system --create-home --shell /bin/bash "$APP_USER"
    fi
}

create_directories() {
    echo "Creating directories..."
    
    mkdir -p "$INSTALL_DIR"
    mkdir -p "/var/log"
    mkdir -p "/var/run"
    
    # Создание директорий для логов
    touch "/var/log/webapp.log"
    touch "/var/log/webapp_monitor.log"
    
    # Установка прав
    chown -R "$APP_USER:$APP_GROUP" "$INSTALL_DIR"
    chown "$APP_USER:$APP_GROUP" "/var/log/webapp.log"
    chown "$APP_USER:$APP_GROUP" "/var/log/webapp_monitor.log"
    chown "$APP_USER:$APP_GROUP" "/var/run"
}

install_application() {
    echo "Installing application files..."
    
    # Копирование файлов
    cp app.py "$INSTALL_DIR/"
    cp monitor.sh "$INSTALL_DIR/"
    cp monitor.conf "$INSTALL_DIR/"
    
    # Установка прав на исполнение
    chmod +x "$INSTALL_DIR/app.py"
    chmod +x "$INSTALL_DIR/monitor.sh"
    
    # Настройка прав
    chown -R "$APP_USER:$APP_GROUP" "$INSTALL_DIR"
}

configure_cron() {
    echo "Configuring cron job..."
    
    # Создание cron задачи для регулярного запуска мониторинга
    CRON_JOB="* * * * * $APP_USER $INSTALL_DIR/monitor.sh >> /var/log/webapp_cron.log 2>&1"
    
    # Добавление в crontab
    (crontab -l 2>/dev/null | grep -v "$INSTALL_DIR/monitor.sh"; echo "$CRON_JOB") | crontab -
    
    # Добавление автозапуска при старте системы
    STARTUP_JOB="@reboot $APP_USER $INSTALL_DIR/monitor.sh >> /var/log/webapp_startup.log 2>&1"
    (crontab -l 2>/dev/null | grep -v "@reboot.*monitor.sh"; echo "$STARTUP_JOB") | crontab -
}

configure_systemd() {
    echo "Configuring systemd service..."
    
    # Создание systemd сервиса
    cat > "/etc/systemd/system/$SERVICE_NAME.service" << EOF
[Unit]
Description=Web Application Monitor
After=network.target

[Service]
Type=simple
User=$APP_USER
Group=$APP_GROUP
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/monitor.sh
Restart=always
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
    
    # Включение и запуск сервиса
    systemctl daemon-reload
    systemctl enable "$SERVICE_NAME.service"
    systemctl start "$SERVICE_NAME.service"
}

update_system() {
    echo "Updating monitoring system..."
    
    # Остановка сервиса перед обновлением
    if systemctl is-active --quiet "$SERVICE_NAME.service"; then
        systemctl stop "$SERVICE_NAME.service"
    fi
    
    # Копирование новых файлов
    install_application
    
    # Перезапуск сервиса
    systemctl start "$SERVICE_NAME.service"
    
    echo "Update completed successfully"
}

show_usage() {
    echo "Usage: $0 {install|update|uninstall}"
    echo "  install   - Install the monitoring system"
    echo "  update    - Update the monitoring system"
    echo "  uninstall - Remove the monitoring system"
}

uninstall_system() {
    echo "Uninstalling monitoring system..."
    
    # Остановка и отключение сервиса
    if systemctl is-active --quiet "$SERVICE_NAME.service"; then
        systemctl stop "$SERVICE_NAME.service"
    fi
    if systemctl is-enabled --quiet "$SERVICE_NAME.service"; then
        systemctl disable "$SERVICE_NAME.service"
    fi
    
    # Удаление файлов сервиса
    rm -f "/etc/systemd/system/$SERVICE_NAME.service"
    systemctl daemon-reload
    
    # Удаление cron задач
    crontab -l 2>/dev/null | grep -v "$INSTALL_DIR/monitor.sh" | crontab -
    crontab -l 2>/dev/null | grep -v "@reboot.*monitor.sh" | crontab -
    
    # Удаление приложения
    read -p "Remove application files from $INSTALL_DIR? [y/N]: " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        rm -rf "$INSTALL_DIR"
    fi
    
    echo "Uninstallation completed"
}

# Основная логика
case "${1:-}" in
    install)
        check_privileges
        install_dependencies
        create_user
        create_directories
        install_application
        configure_systemd
        configure_cron
        echo "Installation completed successfully"
        ;;
    update)
        check_privileges
        update_system
        ;;
    uninstall)
        check_privileges
        uninstall_system
        ;;
    *)
        show_usage
        exit 1
        ;;
esac