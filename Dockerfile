FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY remote-signaling/RemoteLink.Signaling.csproj remote-signaling/
RUN dotnet restore remote-signaling/RemoteLink.Signaling.csproj
COPY remote-signaling/ remote-signaling/
WORKDIR /src/remote-signaling
RUN dotnet publish RemoteLink.Signaling.csproj --configuration Release --no-restore \
    --output /app/publish --property:UseAppHost=false

FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS runtime
WORKDIR /app
ENV ASPNETCORE_ENVIRONMENT=Production
COPY --from=build /app/publish/ ./
USER $APP_UID
EXPOSE 10000
ENTRYPOINT ["dotnet", "RemoteLink.Signaling.dll"]
