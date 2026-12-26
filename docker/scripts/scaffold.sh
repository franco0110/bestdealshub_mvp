#!/usr/bin/env bash
set -Eeuo pipefail

APP_DIR="${APP_DIR:-/var/www/html}"
mkdir -p "${APP_DIR}"

if [[ -f "${APP_DIR}/artisan" ]]; then
    echo "ERROR: ${APP_DIR}/artisan already exists; refusing to scaffold over an application." >&2
    exit 1
fi

while IFS= read -r entry; do
    case "${entry}" in
        vendor|node_modules|storage|.env) ;;
        *)
            echo "ERROR: ${APP_DIR} contains '${entry}'. Move it before scaffolding." >&2
            exit 1
            ;;
    esac
done < <(find "${APP_DIR}" -mindepth 1 -maxdepth 1 -printf '%f\n')

staging_dir="$(mktemp -d /tmp/bestdealshub-laravel.XXXXXX)"
trap 'rm -rf -- "${staging_dir}"' EXIT

echo "==> Installing the Laravel CLI in the setup container..."
curl -fsSL https://laravel.com/install.sh | sh
export PATH="${HOME}/.laravel/bin:${PATH}"

echo "==> Creating the Laravel React starter kit..."
laravel new "${staging_dir}/app" --php --react --database=pgsql --pest --no-boost
cd "${staging_dir}/app"

echo "==> Installing Horizon and Reverb..."
composer require laravel/horizon --no-interaction
php artisan horizon:install --no-interaction
php artisan install:broadcasting --reverb --no-interaction

if ! grep -q 'configureEcho' resources/js/app.tsx; then
    echo "ERROR: Broadcasting installation did not configure Echo in resources/js/app.tsx." >&2
    exit 1
fi

echo "==> Validating the generated application..."
for required_file in artisan composer.lock package-lock.json config/horizon.php config/reverb.php routes/channels.php resources/js/app.tsx; do
    if [[ ! -f "${required_file}" ]]; then
        echo "ERROR: Laravel scaffolding did not create ${required_file}." >&2
        exit 1
    fi
done

echo "==> Copying the generated application into ${APP_DIR}..."
for path in "${staging_dir}/app/"* "${staging_dir}/app/".[!.]*; do
    [[ -e "${path}" ]] || continue
    case "$(basename "${path}")" in
        vendor|node_modules) continue ;;
    esac
    cp -a -n "${path}" "${APP_DIR}/"
done
if [[ -f "${APP_DIR}/.env" ]]; then
    chmod 600 "${APP_DIR}/.env"
fi
echo "==> Laravel scaffolding completed."
